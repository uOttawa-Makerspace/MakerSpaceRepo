# frozen_string_literal: true

require "rails_helper"

# A calendar page left open keeps showing its events when their time comes: FullCalendar then writes each event's
# class list again (future, today, past).
RSpec.describe "A calendar left open past an event's start", type: :system, skip_bullet: true do
  include_context "with the browser in Toronto time"

  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }
  let(:starts) { Time.find_zone!("America/Toronto").local(2027, 3, 16, 10) }

  before do
    create(:staff_space, user: admin, space: space)
    shift = create(:event, space: space, title: "Morning shift", event_type: "shift", draft: false,
                           start_time: starts, end_time: starts + 2.hours)
    create(:event_assignment, event: shift, user: admin)
    create(:staff_unavailability, user: admin, title: "Dentist", start_time: starts, end_time: starts + 2.hours)
  end

  # Takes the browser's clock to an instant, and tells the page it is looked at again, as FullCalendar expects
  # after a while away: it then reads the clock without waiting for its next timer.
  def move_browser_clock_to(instant)
    page.execute_script(<<~JS, instant.to_i * 1000)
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

  def animation_of(title)
    event = find("#calendar .fc-event", text: title)
    page.evaluate_script("getComputedStyle(arguments[0]).animationName", event)
  end

  def reduce_motion(value)
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia",
                                    features: [{ name: "prefers-reduced-motion", value: value }])
  end

  it "fades an event in, and not for someone who asks for less motion", js: true do
    log_in_as(admin, to: staff_my_calendar_index_path(date: "2027-03-16"))
    expect(animation_of("Morning shift")).to eq("calendar-frame-fade-in")

    reduce_motion("reduce")
    page.refresh

    expect(animation_of("Morning shift")).to eq("none")
  ensure
    reduce_motion("")
  end

  {
    "admin calendar" => [:admin_calendar_index_path, "Morning shift"],
    "staff work calendar" => [:staff_my_calendar_index_path, "Morning shift"],
    "unavailabilities page" => [:staff_unavailabilities_path, "Dentist"]
  }.each do |name, (route, title)|
    it "keeps the events of the #{name} visible", js: true do
      log_in_as(admin, to: public_send(route, date: "2027-03-16"))
      expect(page).to have_css("#calendar .fc-event", text: title, visible: :all)
      move_browser_clock_to(starts - 1.day)
      expect(page).to have_css("#calendar .fc-event.fc-event-future", text: title)

      move_browser_clock_to(starts + 1.day)

      expect(page).to have_css("#calendar .fc-event.fc-event-past", text: title, visible: :all)
      wait_for_page_settled
      expect(page).to have_css("#calendar .fc-event.fc-event-past", text: title, visible: :visible)
    end
  end
end
