# frozen_string_literal: true

# Clicks on buttons that ask for confirmation, and on buttons the page may
# still be scrolling past, for the browser specs.
#
# Each helper brings its button into view at once before clicking it. The page
# asks for smooth scrolling (Bootstrap's `scroll-behavior: smooth`), so the
# scroll chromedriver makes before a click is animated, and its press can land
# while the page is still moving: it hits whatever slid under the pointer and is
# lost without an error, and no prompt opens. An instant scroll first leaves
# chromedriver nothing to animate. Turning smooth scrolling off for the whole
# browser is no substitute: Chrome then scrolls a page's autofocused field back
# into view on the first mouse input, under a press aimed lower down the page.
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
    page.execute_script("arguments[0].scrollIntoView({ behavior: 'instant', block: 'center' })", element)
    element.click
  end

  private

  def confirming_button(button)
    button.is_a?(Capybara::Node::Element) ? button : find_button(button)
  end
end

RSpec.configure do |config|
  config.include ConfirmClickHelpers, type: :system
end
