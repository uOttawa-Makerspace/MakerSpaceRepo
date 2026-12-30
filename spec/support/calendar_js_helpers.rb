# frozen_string_literal: true

# Helpers for the calendar page-script system specs (spec/system/js/calendars).
# The server clock is frozen by the example (travel_to); the browser keeps its
# real clock, so the visible week is chosen by the date in the page's address
# (date=).
module CalendarJsHelpers
  # A day of the week of Sun 2027-03-14.
  WEEK_DAY = "2027-03-16"

  TORONTO = ActiveSupport::TimeZone["America/Toronto"]

  # The instant (UTC) of a datetime-local value: the modals read their fields
  # as Toronto wall-clock time, like the calendars.
  def toronto_utc(field_value)
    TORONTO.parse(field_value).utc
  end

  # The admin calendar page attaches its event modal's handlers once the
  # script's own fetch has returned, which can be after the calendar title is
  # drawn. It then marks the modal ready (and enables "+ Add Event").
  def wait_for_admin_calendar_scripts
    expect(page).to have_css("#eventModal[data-ready='true']", visible: :all)
    page.execute_script("window.sameDocument = true")
  end

  # A dialog save closes the dialog and redraws the calendar in the same document: no page was loaded since
  # the calendar scripts were ready.
  def expect_saved_in_place
    expect(page).to have_no_css("#eventModal.show")
    expect(page.evaluate_script("window.sameDocument")).to be(true)
  end

  # Types into a datetime-local field the way a person would (Capybara fires
  # input and change for it).
  def fill_datetime(field, local_value)
    fill_in field, with: Time.strptime(local_value, "%Y-%m-%dT%H:%M")
  end

  def calendar_event(title)
    page.find(".fc-event", text: title, visible: :all)
  end

  # Opens the page again in a theme ("light" or "dark").
  def reload_in_theme(theme)
    page.driver.browser.manage.add_cookie(name: "theme", value: theme, path: "/")
    page.refresh
    expect(page).to have_css("html[data-bs-theme='#{theme}']")
  end

  # The contrast of a text with each colour of the fill behind it (WCAG 1.4.3): `filled` is the element with the
  # fill, `text` the selector of the text in it.
  def contrasts(filled, text)
    filled.evaluate_script(<<~'JS', text)
      (() => {
        const channels = (text) => [...text.matchAll(/(rgb|color\(srgb)[( ]([^)]*)\)/g)].map(([, kind, parts]) =>
          parts.split(/[ ,]+/).slice(0, 3).map((part) => Number(part) / (kind === "rgb" ? 255 : 1)));
        const light = (colour) => {
          const [r, g, b] = colour.map((c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
          return 0.2126 * r + 0.7152 * g + 0.0722 * b;
        };
        const style = getComputedStyle(this);
        const fills = channels(style.backgroundImage === "none" ? style.backgroundColor : style.backgroundImage);
        if (!fills.length) throw new Error(`no fill on ${this.className}`);
        const [ink] = channels(getComputedStyle(this.querySelector(arguments[0])).color);
        return fills.map((fill) => {
          const [low, high] = [light(ink), light(fill)].sort((a, b) => a - b);
          return (high + 0.05) / (low + 0.05);
        });
      })()
    JS
  end

  # The value a datetime-local field shows for an instant: its Toronto wall
  # clock, as YYYY-MM-DDTHH:MM.
  def toronto_field(time)
    time.in_time_zone(TORONTO).strftime("%Y-%m-%dT%H:%M")
  end

  # A one-event ICS feed (UTC times).
  def ics_feed(uid:, summary:, starts:, ends:, rrule: nil)
    lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN", "BEGIN:VEVENT", "UID:#{uid}",
             "DTSTAMP:20270101T000000Z", "DTSTART:#{starts.utc.strftime('%Y%m%dT%H%M%SZ')}",
             "DTEND:#{ends.utc.strftime('%Y%m%dT%H%M%SZ')}", "SUMMARY:#{summary}"]
    lines << "RRULE:#{rrule}" if rrule
    (lines + ["END:VEVENT", "END:VCALENDAR"]).join("\r\n") + "\r\n"
  end

  # Opens the "Custom Values" accordion of the event or unavailability modal
  # and waits until it has finished opening.
  def open_custom_values
    find("#accordion .accordion-button").click
    expect(page).to have_css("#customFieldsCollapse.show")
  end

  def field_value(id)
    page.evaluate_script("document.getElementById('#{id}').value")
  end
end

RSpec.configure do |config|
  config.include CalendarJsHelpers, type: :system

  # `browser_zone: "America/Toronto"` runs the example with the browser's
  # time zone set through DevTools, so expectations built from browser-side
  # dates do not depend on the host zone. The override is cleared afterwards
  # because the Chrome session is reused.
  config.before(:each, :browser_zone, type: :system) do |example|
    page.driver.browser.execute_cdp("Emulation.setTimezoneOverride", timezoneId: example.metadata[:browser_zone])
  end
  config.after(:each, :browser_zone, type: :system) do
    page.driver.browser.execute_cdp("Emulation.setTimezoneOverride", timezoneId: "")
  end
end
