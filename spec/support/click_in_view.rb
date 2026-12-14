# frozen_string_literal: true

# Before every click in a browser spec, the element is scrolled to the middle
# of the window at once, and a focused field the scroll left out of the window
# is blurred. The page scrolls smoothly (Bootstrap's `scroll-behavior: smooth`),
# and this stops three scrolls from moving the page under the press:
# - chromedriver's own smooth scroll to an element out of view before a press;
# - headless Chrome's scroll back to the focused field on the first mouse input;
# - the smooth scroll to the first empty field of a form the browser refuses.
# Do not focus the clicked element instead: a Tom Select picker opens on focus
# and then closes on the press. Turning smooth scrolling off does not help: the
# scroll back to the focused field still runs. As every click centres its
# element, a spec asserting the page did not scroll must click elements in the
# top half of the window or measure after the click's own scroll.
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
      if (focused) {
        var box = focused.getBoundingClientRect();
        if (box.bottom < 0 || box.top > window.innerHeight) focused.blur();
      }
    JS
  end
end

Capybara::Selenium::ChromeNode.prepend(ClickInView)
