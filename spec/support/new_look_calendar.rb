# frozen_string_literal: true

# An admin in a space of their own, and what the examples put on its Tuesday, March 16, 2027.
RSpec.shared_context "with the calendar of a space" do
  include_context "with the browser in Toronto time"

  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }

  before { create(:staff_space, user: admin, space: space) }

  def staff_with(name, color)
    create(:user, :staff, name: name, space_id: space.id).tap do |user|
      create(:staff_space, user: user, space: space, color: color)
    end
  end

  def at(hour, day = 16) = Time.find_zone!("America/Toronto").local(2027, 3, day, hour)

  # From one time to another, or for the hours of that Tuesday.
  def away(user, from, to, title: "Lecture", **attributes)
    from, to = [from, to].map { |time| time.is_a?(Integer) ? at(time) : time }
    create(:staff_unavailability, user: user, title: title, start_time: from, end_time: to, **attributes)
  end

  def shift(title, hour, *people, hours: 1, draft: false)
    event = create(:event, space: space, title: title, event_type: "shift", draft: draft,
                           start_time: at(hour), end_time: at(hour) + hours.hours)
    people.each { |user| create(:event_assignment, event: event, user: user) }
  end

  def open_calendar(**params)
    log_in_as(admin, to: admin_calendar_index_path(date: "2027-03-16", **params))
    wait_for_admin_calendar_scripts
  end

  def tuesday = find("#calendar .fc-timegrid-col[data-date='2027-03-16']")

  def drawn_event(title) = find("#calendar .fc-timegrid-event", text: title)

  # Its top, bottom, left and right edge in the window.
  def box(element)
    element.evaluate_script(<<~JS)
      (() => { const r = this.getBoundingClientRect(); return [r.top, r.bottom, r.left, r.right] })()
    JS
  end

  def press_key(key) = page.driver.browser.action.send_keys(key).perform

  def drag(from, by)
    page.driver.browser.action.move_to_location(*from.map(&:round)).click_and_hold.move_by(*by).release.perform
  end
end

RSpec.shared_context "with the new look of the admin calendar" do
  include_context "with the calendar of a space"

  before { NewLook.new(:calendar).choose(admin, true) }
end
