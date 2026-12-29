# frozen_string_literal: true

require "rails_helper"

# "Today" on a calendar (its button, the highlighted day and the now line) is Toronto's, whatever the time zone of
# the browser. Late on a Saturday evening in Toronto it is already next week in Paris.
RSpec.describe "Today on a calendar, in a browser set to another time zone", type: :system, skip_bullet: true do
  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }
  let(:saturday_night) { Time.find_zone!("America/Toronto").local(2027, 3, 20, 23, 30) }

  before { create(:staff_space, user: admin, space: space) }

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

  {
    "admin calendar" => :admin_calendar_index_path,
    "staff work calendar" => :staff_my_calendar_index_path,
    "unavailabilities page" => :staff_unavailabilities_path
  }.each do |name, route|
    it "takes the #{name} to Toronto's week and day", js: true, browser_zone: "Europe/Paris" do
      log_in_as(admin, to: public_send(route, date: "2027-03-02"))
      expect(page).to have_css("#calendar .fc-toolbar-title", text: "Feb 28 – Mar 6, 2027")
      move_browser_clock_to(saturday_night)

      find("#calendar .fc-today-button").click

      expect(page).to have_css("#calendar .fc-toolbar-title", text: "Mar 14 – 20, 2027")
      expect(page).to have_css("#calendar .fc-timegrid-col.fc-day-today[data-date='2027-03-20']")
      wait_until("the date stayed in the address") { !page.current_url.include?("date=") }
    end
  end

  it "draws the now line at Toronto's time", js: true, browser_zone: "Europe/Paris" do
    log_in_as(admin, to: admin_calendar_index_path(date: "2027-03-02"))
    expect(page).to have_css("#calendar .fc-toolbar-title", text: "Feb 28 – Mar 6, 2027")
    move_browser_clock_to(Time.find_zone!("America/Toronto").local(2027, 3, 16, 12))
    find("#calendar .fc-today-button").click

    line = find("#calendar .fc-timegrid-now-indicator-line", visible: :all)
    noon = find("#calendar .fc-timegrid-slot-lane[data-time='12:00:00']", visible: :all)

    expect(line.evaluate_script("this.getBoundingClientRect().top")).to be_within(2).of(
      noon.evaluate_script("this.getBoundingClientRect().top")
    )
  end
end
