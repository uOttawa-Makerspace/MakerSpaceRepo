# frozen_string_literal: true

# Clicks on buttons that ask for confirmation, and on buttons the page may
# still be scrolling past, for the browser specs.
#
# Each helper focuses its button and brings it into view at once before
# clicking it. The page asks for smooth scrolling (Bootstrap's
# `scroll-behavior: smooth`), so a scroll made while the click is under way is
# animated, and the press can land while the page is still moving: it hits
# whatever slid under the pointer and is lost without an error, so no prompt
# opens and no row is added. Two scrolls would otherwise run:
# - chromedriver scrolls a button that is out of view before pressing it. That
#   scroll is smooth too, so chromedriver reads the button where it was, off
#   the screen, and after a second of checks gives up with "element click
#   intercepted" at that point. A plain click on a button below the fold only
#   passes because Capybara then scrolls instantly and clicks again, which it
#   cannot do when the failed press took its whole wait. An instant scroll
#   first leaves chromedriver nothing to scroll.
# - headless Chrome scrolls the page back to its focused element on the first
#   mouse input it gets after a page load (a mouse move is enough; later
#   inputs do not). On a page with an autofocused field that is a long smooth
#   scroll back to the field, under a press aimed lower down. With the button
#   itself focused first, that scroll has nothing to do; the click focuses the
#   button anyway.
# Turning smooth scrolling off for the whole browser is no substitute: the
# scroll back to the focused field still runs on the first mouse input, under a
# press aimed lower down the page.
#
# `button` is the button's text (or id), found enabled within the current scope,
# as a confirming button is only enabled once its controller connected; or an
# element already found. `text` is the prompt expected, as for accept_confirm.
module ConfirmClickHelpers
  def accept_confirm_click(button, text = nil)
    target = confirming_button(button)
    accept_confirm(text) { click_in_view(target) }
  end

  def dismiss_confirm_click(button, text = nil)
    target = confirming_button(button)
    dismiss_confirm(text) { click_in_view(target) }
  end

  # Also for a press made while the page may still be moving: a form the
  # browser refuses scrolls smoothly to its first empty field, and that
  # animation runs on after the field shows its message and takes typing. The
  # instant scroll stops it.
  def click_in_view(element)
    bring_into_view(element)
    element.click
  end

  # Focuses the element and scrolls it to the middle of the window at once.
  def bring_into_view(element)
    page.execute_script(<<~JS, element)
      arguments[0].focus({ preventScroll: true });
      arguments[0].scrollIntoView({ behavior: "instant", block: "center" });
    JS
  end

  private

  def confirming_button(button)
    button.is_a?(Capybara::Node::Element) ? button : find_button(button)
  end
end

RSpec.configure do |config|
  config.include ConfirmClickHelpers, type: :system
end
