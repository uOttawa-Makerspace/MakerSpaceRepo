# frozen_string_literal: true

# What a page must satisfy on a 390px phone, shared by the phone specs
# (spec/system/phone_overflow_spec.rb) and the browser page crawl
# (spec/support/page_crawl_browser.rb).
#
# 1. No visible element (fully transparent ones do not count) crosses the screen edge. The page itself hides
#    horizontal scrolling (html and body), so the check measures the elements,
#    not the scroll width. A part that scrolls on purpose (carousel, responsive
#    table) is skipped; a part that is merely clipped (the footer) is not. Of
#    nested crossing elements, the outermost is reported, and each one inside
#    it that sticks out further than all those around it.
# 2. Every visible menu button (navbar toggler, offcanvas or collapse toggle)
#    leads to something the user can use: a menu has at least one visible link
#    or control, any other collapsible part has some text or a control.
module PhoneCheck
  WIDTH = 390
  HEIGHT = 844

  # Names an element by tag, id and classes, with digits in ids replaced so a
  # record's id does not change the name. One with neither id nor class is
  # named after what it is in, so two in different places can be told apart.
  DESCRIBE = <<~JS
    function describe(el) {
      var classes = (el.getAttribute("class") || "").split(/\\s+/).filter(Boolean).join(".");
      var name = el.tagName.toLowerCase() + (el.id ? "#" + el.id.replace(/\\d+/g, "N") : "") + (classes ? "." + classes : "");
      return el.id || classes || el === document.body ? name : describe(el.parentElement) + " > " + name;
    }
  JS

  CROSSING_ELEMENTS = <<~JS.freeze
    (function () {
      #{DESCRIBE}
      var width = document.documentElement.clientWidth;
      var scrolls = /(auto|scroll)/;
      var crossing = Array.from(document.body.querySelectorAll("*")).filter(function (el) {
        var r = el.getBoundingClientRect();
        if (r.width === 0 || r.height === 0 || (r.right <= width + 1 && r.left >= -1)) return false;
        for (var a = el; a && a !== document.body; a = a.parentElement) {
          var s = getComputedStyle(a);
          if (s.position === "fixed" || s.visibility === "hidden" || s.opacity === "0") return false;
          if (a !== el && scrolls.test(s.overflowX)) return false;
        }
        return true;
      });
      return crossing.filter(function (el) {
        var around = crossing.filter(function (other) { return other !== el && other.contains(el); })
          .map(function (other) { return other.getBoundingClientRect(); });
        if (around.length === 0) return true;
        var r = el.getBoundingClientRect();
        return r.right > Math.max(width, ...around.map(function (o) { return o.right; })) + 1 ||
          r.left < Math.min(0, ...around.map(function (o) { return o.left; })) - 1;
      }).map(describe);
    })()
  JS

  HELPERS = <<~JS.freeze
    #{DESCRIBE}
    var CONTROLS = "a[href], button, input:not([type=hidden]), select, textarea, summary, [role=button]";
    function shown(el) {
      return el.getClientRects().length > 0 && getComputedStyle(el).visibility !== "hidden";
    }
    // Whether el, or an ancestor below root, is not displayed. A closed offcanvas is also
    // visibility hidden, so only the open check (`seen`) looks at that.
    function hiddenInside(el, root, seen) {
      for (var a = el; a && a !== root; a = a.parentElement) {
        var s = getComputedStyle(a);
        if (s.display === "none" || (seen && s.visibility === "hidden")) return true;
      }
      return false;
    }
    function usable(el) {
      return !el.disabled && el.getAttribute("aria-hidden") !== "true" && !el.hasAttribute("data-bs-dismiss") &&
        !el.classList.contains("btn-close");
    }
    function controlsIn(root, open) {
      return Array.from(root.querySelectorAll(CONTROLS)).filter(function (el) {
        return usable(el) && (open ? shown(el) && !hiddenInside(el, document.body, true) : !hiddenInside(el, root, false));
      }).length;
    }
    function textIn(root) { return (root.innerText || root.textContent || "").trim().length; }
  JS

  # The visible menu buttons of the page, each tagged data-phone-toggle so the
  # crawl can click it: the selector of what it opens, whether that is a menu
  # (navbar, offcanvas) or another collapsible part, how many usable links or
  # controls (and how much text) it holds, and the button's own name. The
  # target is closed, so this counts what would show once it is opened:
  # nothing inside it is hidden on its own.
  MENU_BUTTONS = <<~JS.freeze
    (function () {
      #{HELPERS}
      var toggles = document.querySelectorAll('.navbar-toggler, [data-bs-toggle="collapse"], [data-bs-toggle="offcanvas"]');
      return Array.from(toggles).filter(function (t) { return t.matches("button, a, [role=button], .navbar-toggler") && shown(t); }).map(function (toggle, i) {
        toggle.setAttribute("data-phone-toggle", i);
        var selector = toggle.getAttribute("data-bs-target") || toggle.getAttribute("href");
        var roots = selector && selector !== "#" ? Array.from(document.querySelectorAll(selector)) : [];
        var menu = toggle.classList.contains("navbar-toggler") || toggle.getAttribute("data-bs-toggle") === "offcanvas" ||
          roots.some(function (r) { return r.matches(".navbar-collapse, .offcanvas"); });
        return { index: i, toggle: describe(toggle), target: selector, found: roots.length, menu: menu,
                 offcanvas: toggle.getAttribute("data-bs-toggle") === "offcanvas",
                 controls: roots.reduce(function (n, r) { return n + controlsIn(r, false); }, 0),
                 text: roots.reduce(function (n, r) { return n + textIn(r); }, 0) };
      });
    })()
  JS

  MOVING = %w[collapsing showing hiding].freeze
  MOVING_TEST = MOVING.map { |name| "r.classList.contains('#{name}')" }.join(" || ")

  # Whether what the selector names is fully open, fully closed, or moving,
  # and how many usable links or controls show in it now.
  TARGET_STATE = <<~JS.freeze
    (function (selector) {
      #{HELPERS}
      var roots = Array.from(document.querySelectorAll(selector));
      var moving = roots.some(function (r) { return #{MOVING_TEST}; });
      var open = roots.length > 0 && roots.every(function (r) { return r.classList.contains("show"); });
      return { moving: moving, open: open,
               controls: roots.reduce(function (n, r) { return n + controlsIn(r, true); }, 0),
               text: roots.reduce(function (n, r) { return n + textIn(r); }, 0) };
    })(arguments[0])
  JS

  module_function

  # Digits in a selector (a record's id) are written N so the message is the same on every run.
  def name_of(selector) = selector.to_s.gsub(/\d+/, "N")

  # The messages for the menu buttons whose target is missing or leads to
  # nothing usable.
  def menu_problems(buttons, once_open: false)
    buttons.filter_map do |button|
      if button["found"].zero?
        "menu button #{button['toggle']} points at #{name_of(button['target']).inspect}, which is not on the page"
      elsif button["controls"].zero? && (button["menu"] || button["text"].zero?)
        suffix = " once open" if once_open
        "menu #{name_of(button['target'])} (#{button['toggle']}) has no usable link or control#{suffix}"
      end
    end
  end
end

# Example helpers for specs that check a page on a phone.
module PhoneCheckHelpers
  def resize_to_phone = resize_to_width(PhoneCheck::WIDTH)

  # Sizes the window and waits until the page has that width.
  def resize_to_width(width)
    page.current_window.resize_to(width, PhoneCheck::HEIGHT)
    wait_until("a window #{width} pixels wide") { page.evaluate_script("window.innerWidth") == width }
  end

  # Runs the block with the window at phone size, then puts the size back.
  def on_phone
    desktop = page.current_window.size
    begin
      resize_to_phone
      yield
    ensure
      page.current_window.resize_to(*desktop)
    end
  end

  def crossing_elements = page.evaluate_script(PhoneCheck::CROSSING_ELEMENTS)

  # Waits for what the user would see of a page built by its scripts: the
  # controllers it downloads on demand (the calendars) are in place, its data
  # tables are built, and it has settled.
  def wait_for_built_page
    expect(page).to have_no_css("html[data-controllers-loading], [data-datatable]:not(.dataTable)", visible: :all)
    wait_for_page_settled
  end

  def menu_buttons = page.evaluate_script(PhoneCheck::MENU_BUTTONS)

  def target_state(selector) = page.evaluate_script(PhoneCheck::TARGET_STATE, selector)

  # Everything wrong with the page on a phone, as sorted sentences. Each menu
  # is clicked open the first time it shows up for a role (`opened` keeps the
  # menus already tried); every other page only has the content of its menu
  # buttons' targets checked.
  def phone_problems(role, opened)
    buttons = menu_buttons
    problems = crossing_elements.map { |name| "crosses the screen edge: #{name}" }
    problems.concat(PhoneCheck.menu_problems(buttons))
    buttons.each do |button|
      next if button["found"].zero? || !opened.add?([role, button["target"]])

      problems.concat(open_and_check(button))
    end
    problems.sort
  end

  # Clicks the button as a user would (unless its target is open from the start),
  # waits for the menu to finish opening, checks what shows, and closes it again
  # so the next button is reachable.
  def open_and_check(button)
    return [] if target_state(button["target"])["open"] # shown from the start: the button closes it

    PhoneCheck.menu_problems([open_and_read(button)], once_open: true)
  rescue Capybara::ExpectationNotMet, Capybara::ElementNotFound, Selenium::WebDriver::Error::ElementClickInterceptedError,
         Selenium::WebDriver::Error::ElementNotInteractableError => e
    target = PhoneCheck.name_of(button["target"])
    ["menu #{target} (#{button['toggle']}) cannot be opened and closed with a tap: #{e.class.name.demodulize}"]
  end

  # Taps the button open, reads what shows, taps it closed; returns the button's
  # record with what was read.
  def open_and_read(button)
    target = button["target"]
    toggle = "[data-phone-toggle='#{button['index']}']"
    wait_for_app_js
    find(toggle).click
    wait_until("#{target} still opening") { settled_state(target, open: true) }
    shown = button.merge(target_state(target).slice("controls", "text"))
    # An open offcanvas panel covers its button; the user closes it with its close button.
    find(button["offcanvas"] ? "#{target} [data-bs-dismiss='offcanvas']" : toggle).click
    wait_until("#{target} still closing") { settled_state(target, open: false) }
    shown
  end

  # Whether the target has finished moving and is open (or closed).
  def settled_state(selector, open:)
    state = target_state(selector)
    !state["moving"] && state["open"] == open
  end
end

RSpec.configure { |config| config.include PhoneCheckHelpers, type: :system }
