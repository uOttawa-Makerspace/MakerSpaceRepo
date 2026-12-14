# frozen_string_literal: true

# Every click in a browser spec (click, double_click, right_click, and the
# clicks behind check, uncheck, choose and select) first scrolls its element to
# the middle of the window at once, and takes the focus away from a field the
# scroll left out of the window. The page asks for smooth scrolling
# (Bootstrap's `scroll-behavior: smooth`), and three scrolls would otherwise
# move the page under the press:
#
# - chromedriver scrolls an element that is out of view before pressing it.
#   That scroll is animated, so chromedriver reads the element where it was,
#   off the window, and after a second of checks gives up with "element click
#   intercepted" at that point. Capybara then scrolls instantly and clicks
#   again, which it cannot do when the failed press took its whole wait. With
#   the element already in view chromedriver has nothing to scroll.
# - Headless Chrome scrolls the page back to its focused element on the first
#   mouse input after a page load (a mouse move is enough; later inputs do
#   not). On a page with an autofocused field that is a long smooth scroll
#   back to the field, under a press aimed lower down. With that field
#   blurred first, the scroll has nothing to do; the press would blur it
#   anyway. Only a field out of the window is blurred, and the clicked
#   element is not focused first: that would run its focus handlers before
#   the press instead of with it, and a Tom Select picker opened by its focus
#   then closes on the press.
# - A form the browser refuses scrolls smoothly to its first empty field, and
#   that animation runs on after the field shows its message and takes typing.
#   The instant scroll stops it.
#
# Turning smooth scrolling off for the whole browser is no substitute: the
# scroll back to the focused field still runs on the first mouse input.
module ClickInView
  def click(*, **)
    bring_into_view
    super
  end

  def double_click(*, **)
    bring_into_view
    super
  end

  def right_click(*, **)
    bring_into_view
    super
  end

  private

  def bring_into_view
    driver.execute_script(<<~JS, self)
      arguments[0].scrollIntoView({ behavior: "instant", block: "center" });
      var focused = document.activeElement;
      var box = focused.getBoundingClientRect();
      if (box.bottom < 0 || box.top > window.innerHeight) focused.blur();
    JS
  end
end

Capybara::Selenium::ChromeNode.prepend(ClickInView)
