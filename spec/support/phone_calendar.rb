# frozen_string_literal: true

# What day it is for the pages of the browser. "with a phone to leave" takes the clocks off again.
module BrowserClockHelpers
  # What day the browser says it is, from that hour in Toronto on, for every page opened from here: the clock of the
  # machine would move "today" into the weeks an example shows.
  def browser_today(date, hour: 12, minute: 0)
    instant = Time.find_zone!("America/Toronto").local(date.year, date.month, date.day, hour, minute)
    script = page.driver.browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
      (() => {
        const RealDate = window.Date;
        const ahead = #{instant.to_i * 1000} - RealDate.now();
        window.Date = class extends RealDate {
          constructor(...args) {
            if (args.length) super(...args);
            else super(RealDate.now() + ahead);
          }
          static now() { return RealDate.now() + ahead; }
        };
      })();
    JS
    (@browser_clocks ||= []) << script["identifier"]
  end

  # A page left open while the time passes, then looked at again.
  def look_again_at(time)
    page.execute_script(<<~JS, time.to_i * 1000)
      const RealDate = window.Date;
      const ahead = arguments[0] - RealDate.now();
      window.Date = class extends RealDate {
        constructor(...args) {
          if (args.length) super(...args);
          else super(RealDate.now() + ahead);
        }
        static now() { return RealDate.now() + ahead; }
      };
      document.dispatchEvent(new Event("visibilitychange"));
    JS
  end
end

# A phone for the calendar pages: its width and height, with touch, so that the media queries, touches and taps are
# those of one. A group that takes it includes "with a phone to leave", since the browser is reused.
module PhoneCalendarHelpers
  include BrowserClockHelpers

  def as_a_phone(width: 390, height: 844)
    @as_a_phone = true
    browser = page.driver.browser
    browser.execute_cdp("Emulation.setDeviceMetricsOverride",
                        width: width, height: height, deviceScaleFactor: 1, mobile: true)
    browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: true, maxTouchPoints: 1)
  end

  def leave_the_phone
    browser = page.driver.browser
    @browser_clocks&.each do |identifier|
      browser.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: identifier)
    end
    return unless @as_a_phone

    browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
    browser.execute_cdp("Emulation.setTouchEmulationEnabled", enabled: false)
  end

  def head = find(".calendar-phone-head")

  # The button of a day of the head's week, by its date.
  def day_button(date) = head.find(".calendar-phone-week [data-date='#{date}']")

  def shown_day = head.find(".calendar-phone-week [aria-current='date']")["data-date"]

  def view_button(name) = head.find(".calendar-phone-views button", exact_text: name)

  def address_params
    Rack::Utils.parse_query(URI.parse(page.current_url).query).slice("date", "view")
  end

  def touch(type, across = nil, down = nil)
    points = across ? [{ x: across, y: down }] : []
    page.driver.browser.execute_cdp("Input.dispatchTouchEvent", type: type, touchPoints: points)
  end

  def tap_at(across, down)
    touch("touchStart", across, down)
    touch("touchEnd")
  end

  # The middle of the day's column at a time of the grid, once it is scrolled into view and nothing moves any more: a
  # scroll is told to the page with a later frame, and FullCalendar takes a finger that is down by then for one that
  # scrolls, not one that taps.
  def point_at(time)
    scroll_to_slot(time, "slot.scrollIntoView({ block: 'center', behavior: 'instant' });")
  end

  # The same point, with the page scrolled so that the slot is at a height of the window.
  def point_at_height(time, down)
    scroll_to_slot(time, "window.scrollBy({ top: slot.getBoundingClientRect().top + 3 - #{down.to_f}, " \
                         "behavior: 'instant' });")
  end

  def scroll_to_slot(time, scroll)
    page.evaluate_async_script(<<~JS, time)
      const [time, done] = arguments;
      const slot = document.querySelector(`#calendar .fc-timegrid-slot-lane[data-time='${time}:00']`);
      let scrolled = false;
      const note = () => (scrolled = true);
      window.addEventListener("scroll", note, true);
      #{scroll}
      const frame = (then) => requestAnimationFrame(() => setTimeout(then));
      const wait = (before, still) => frame(() => {
        const row = slot.getBoundingClientRect();
        const column = document.querySelector("#calendar .fc-timegrid-col[data-date]").getBoundingClientRect();
        const now = [column.left + column.width / 2, row.top + 3];
        const same = !scrolled && before && now[0] === before[0] && now[1] === before[1];
        scrolled = false;
        if (!same) return wait(now, 0);
        if (still < 2) return wait(now, still + 1);
        window.removeEventListener("scroll", note, true);
        done(now);
      });
      wait(null, 0);
    JS
  end

  # What of the head and the calendar ends past the window's right edge. The body clips what overflows it, so the
  # page's scrollWidth says nothing: each edge is compared with the window's.
  def past_the_window
    page.evaluate_script(<<~JS)
      [...document.querySelectorAll(".calendar-phone-head button, .calendar-phone-title, #calendar")]
        .filter((el) => el.getClientRects().length &&
                        el.getBoundingClientRect().right > document.documentElement.clientWidth + 0.5)
        .map((el) => el.getAttribute("aria-label") || el.textContent.trim().slice(0, 30) || el.id)
    JS
  end

  # past_the_window with the head on each month of a year, as its controller writes them.
  def past_the_window_in_any_month(year)
    (1..12).flat_map do |month|
      page.evaluate_async_script(<<~JS, Date.new(year, month, 16).iso8601)
        const [day, done] = arguments;
        document.querySelector(".calendar-phone-head").dataset.calendarPhoneHeadDayValue = day;
        requestAnimationFrame(done);
      JS
      past_the_window
    end
  end

  # Whether the first element matching `css` shows in the window: what is drawn at its middle is part of it, so that
  # it is neither scrolled out of sight nor under something else.
  def in_sight?(css)
    page.evaluate_script(<<~JS, css)
      (() => {
        const element = document.querySelector(arguments[0]);
        if (!element) return false;
        const { left, top, width, height } = element.getBoundingClientRect();
        return element.contains(document.elementFromPoint(left + width / 2, top + height / 2));
      })()
    JS
  end

  # Returns once what a touch queued has run.
  def after_the_touch
    page.evaluate_async_script("const done = arguments[0]; requestAnimationFrame(() => setTimeout(done));")
  end
end

# A group's own hook runs while the page is still open; those of the configuration leave it.
RSpec.shared_context "with a phone to leave" do
  include PhoneCalendarHelpers

  after { leave_the_phone }
end
