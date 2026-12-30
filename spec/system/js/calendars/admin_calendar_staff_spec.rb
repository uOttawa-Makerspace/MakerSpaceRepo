# frozen_string_literal: true

require "rails_helper"

# The "Assigned Staff" of the admin calendar's event dialog: "Update" changes only what the person saw and changed
# in the form, whatever happened to the page before the entry was opened.
RSpec.describe "Admin calendar: the people of an event", type: :system do
  include ActiveSupport::Testing::TimeHelpers

  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }
  let!(:worker) { create(:user, :staff, name: "Wanda Worker", space_id: space.id) }

  before do
    create(:staff_space, user: admin, space: space)
    create(:staff_space, user: worker, space: space, color: "#cc3300")
  end

  around { |ex| travel_to(Time.zone.local(2027, 3, 16, 12)) { ex.run } }

  def meeting(title, hour:, people:)
    starts = Time.zone.local(2027, 3, 16, hour)
    event = create(:event, space: space, title: title, event_type: "meeting", draft: false,
                           start_time: starts, end_time: starts + 1.hour)
    people.each { |user| create(:event_assignment, event: event, user: user) }
    event
  end

  def assigned_to(event) = EventAssignment.where(event_id: event.id).order(:id).pluck(:user_id)

  def open_admin_calendar
    log_in_as(admin, to: admin_calendar_index_path(date: CalendarJsHelpers::WEEK_DAY))
    expect(page).to have_css("#calendar .fc-toolbar-title", text: "Mar 14 – 20, 2027")
    wait_for_admin_calendar_scripts
  end

  def calendar_entry(title) = page.find(".fc-timegrid-event", text: title, visible: :all)

  def open_event(title)
    calendar_entry(title).click
    expect_dialog_shown
  end

  def expect_dialog_shown = expect(page).to(have_css("#eventModal[data-shown='true']"))

  def expect_dialog_gone
    expect(page).to have_no_css("#eventModal.show")
    expect(page).to have_no_css(".modal-backdrop")
  end

  def close_dialog
    accept_confirm { find("#eventModal .btn-close").click }
    expect_dialog_gone
  end

  # The chips of the people chosen in the dialog.
  def expect_chosen(*names)
    expect(page).to have_css("#staff_select_container .ts-control .item", count: names.size)
    names.each { |name| expect(page).to have_css("#staff_select_container .ts-control .item", text: name) }
  end

  def take_off(name)
    find("#staff_select_container .ts-control .item", text: name).find(".remove").click
  end

  def pick(name)
    find("#staff_select_container .ts-control").click
    find("#staff_select_container .ts-dropdown .option", text: name).click
    find("#eventModalLabel").click
  end

  def update_description(text)
    open_custom_values
    fill_in "description", with: text
    click_button "Update"
    expect_flash("Event updated successfully.")
    expect_dialog_gone
  end

  # Counts, on the body, the staff rankings the page's script has been given: the mark is set after the script's own
  # steps with the answer have run.
  def count_ranking_answers
    page.execute_script(<<~JS)
      const originalFetch = window.fetch;
      let answers = 0;
      window.fetch = async (url, ...rest) => {
        const response = await originalFetch(url, ...rest);
        if (!String(url).includes("/admin/calendar/staff_conflicts")) return response;
        const json = response.json.bind(response);
        response.json = async () => {
          const value = await json();
          setTimeout(() => { document.body.dataset.rankingAnswers = ++answers; });
          return value;
        };
        return response;
      };
    JS
  end

  def expect_ranking_answers(count) = expect(page).to(have_css("body[data-ranking-answers='#{count}']"))

  # The server keeps its first answer to the staff ranking until the returned queue is given something.
  def hold_first_ranking
    release = Queue.new
    held = false
    allow(StaffSpace).to receive(:conflicts_for).and_wrap_original do |original, *args, **options|
      first = !held
      held = true
      release.pop(timeout: 30) if first
      original.call(*args, **options)
    end
    release
  end

  describe "an answer that comes after the dialog was closed" do
    it "takes nobody off the event opened next", js: true, skip_bullet: true do
      meeting("Early sync", hour: 9, people: [worker])
      late = meeting("Late sync", hour: 14, people: [admin, worker])
      release = hold_first_ranking
      open_admin_calendar
      count_ranking_answers

      open_event("Early sync")
      close_dialog
      release.push(true)
      expect_ranking_answers(1)
      open_event("Late sync")
      expect_ranking_answers(2)

      expect_chosen("Ada Admin", "Wanda Worker")
      update_description("Bring the list")
      expect(assigned_to(late)).to contain_exactly(admin.id, worker.id)
    ensure
      release&.push(true)
    end
  end

  describe "another space chosen in the page's picker, without Go" do
    let!(:other_space) { create(:space, name: "Wood Shop") }

    before do
      create(:staff_space, user: admin, space: other_space)
      create(:staff_space, user: create(:user, :staff, name: "Olive Other"), space: other_space)
    end

    it "keeps the list and the people of the space shown", js: true, skip_bullet: true do
      event = meeting("Team sync", hour: 10, people: [worker])
      open_admin_calendar
      select "Wood Shop", from: "space_id"
      count_ranking_answers

      open_event("Team sync")
      expect_ranking_answers(1)

      expect_chosen("Wanda Worker")
      find("#staff_select_container .ts-control").click
      expect(page).to have_css("#staff_select_container .ts-dropdown .option", text: "Ada Admin")
      expect(page).to have_no_css("#staff_select_container .ts-dropdown .option", text: "Olive Other")
      find("#eventModalLabel").click
      update_description("Same people")
      expect(assigned_to(event)).to eq([worker.id])
    end
  end

  describe "Enter pressed twice on an event" do
    it "opens one dialog, with one layer behind it and none once it is closed", js: true, skip_bullet: true do
      event = meeting("Team sync", hour: 10, people: [worker])
      open_admin_calendar

      calendar_entry("Team sync").send_keys(:enter, :enter)
      expect_dialog_shown

      expect(page).to have_css(".modal-backdrop", count: 1)
      expect_chosen("Wanda Worker")
      close_dialog
      open_event("Team sync")
      update_description("Still here")
      expect(assigned_to(event)).to eq([worker.id])
    end
  end

  describe "the person of an unavailability that is there" do
    it "is shown, cannot be changed, and the next new event takes people again", js: true, skip_bullet: true do
      entry = create(:staff_unavailability, user: worker, title: "Class", start_time: Time.zone.local(2027, 3, 17, 13),
                                            end_time: Time.zone.local(2027, 3, 17, 14))
      open_admin_calendar

      open_event("Wanda Worker - Class")

      expect_chosen("Wanda Worker")
      expect(page).to have_css("#staff_select_container .ts-wrapper.disabled")
      expect(page).to have_css("#staff_select_container .lock-indicator", text: "The person cannot be changed")
      expect(page).to have_css("#staff_select_container .ts-control input[aria-describedby='staff_select_lock_note']",
                               visible: :all)
      expect(page).to have_no_css("#staff_select_container .ts-control .remove")
      expect(staff_field_colour).to eq(type_field_colour)
      click_button "Update"
      expect_flash("Unavailability updated successfully.")
      expect_dialog_gone
      expect(entry.reload.user_id).to eq(worker.id)

      click_button "+ Add Event"
      expect_dialog_shown
      expect(page).to have_no_css("#staff_select_container .lock-indicator")
      expect(page).to have_no_css("#staff_select_container .ts-wrapper.disabled")
      pick("Ada Admin")
      expect_chosen("Ada Admin")
    end
  end

  # The locked person and the locked type are drawn alike.
  def staff_field_colour = background_of("#staff_select_container .ts-control")

  def type_field_colour = background_of("#event_type_select")

  def background_of(css)
    page.evaluate_script("getComputedStyle(document.querySelector('#{css}')).backgroundColor")
  end

  describe "a new event after an unavailability was looked at" do
    it "can take several people", js: true, skip_bullet: true do
      create(:staff_unavailability, user: worker, title: "Class", start_time: Time.zone.local(2027, 3, 17, 13),
                                    end_time: Time.zone.local(2027, 3, 17, 14))
      open_admin_calendar
      open_event("Wanda Worker - Class")
      expect_chosen("Wanda Worker")
      close_dialog

      click_button "+ Add Event"
      expect_dialog_shown
      # the staff field comes first in the form: people before the type
      pick("Ada Admin")
      pick("Wanda Worker")
      select "Meeting", from: "event_type_select"

      expect_chosen("Ada Admin", "Wanda Worker")
    end
  end

  describe "a person who is no longer on the space's staff list" do
    let!(:former) { create(:user, :staff, name: "Frank Former", space_id: space.id) }
    let(:mark) { "(not on the staff list)" }
    let!(:event) { meeting("Meeting", hour: 10, people: [worker, former]) }

    def open_the_meeting
      open_admin_calendar
      count_ranking_answers
      open_event("Meeting for")
      expect_ranking_answers(1)
    end

    it "stays chosen, marked, when only the description is changed", js: true, skip_bullet: true do
      row = EventAssignment.find_by!(event: event, user: former)
      open_the_meeting

      expect_chosen("Wanda Worker", "Frank Former #{mark}")
      update_description("Agenda attached")

      expect(assigned_to(event)).to eq([worker.id, former.id])
      expect(EventAssignment.find_by(id: row.id)).to be_present
      # the automatic title was not stored as typed text
      expect(event.reload.title).to eq("Meeting")
    end

    it "is taken off when the admin takes them off", js: true, skip_bullet: true do
      open_the_meeting

      take_off("Frank Former")
      update_description("Without Frank")

      expect(assigned_to(event)).to eq([worker.id])
    end

    it "is named as such in French", js: true, skip_bullet: true do
      log_in_as(admin, to: admin_calendar_index_path(date: CalendarJsHelpers::WEEK_DAY, locale: :fr))
      wait_for_admin_calendar_scripts

      open_event("Meeting for")

      expect_chosen("Wanda Worker", "Frank Former (n'est pas sur la liste du personnel)")
    end
  end

  describe "a new unavailability" do
    def start_unavailability
      click_button "+ Add Event"
      expect_dialog_shown
      fill_datetime("start_time_field", "2027-03-18T10:00")
      fill_datetime("end_time_field", "2027-03-18T11:00")
    end

    def expect_nobody_chosen
      expect(page).to have_css("#staff_select_container .ts-control input[placeholder='Select a person']")
      expect(page).to have_no_css("#staff_select_container .ts-control .item")
    end

    it "starts with nobody chosen and is not saved without a person", js: true, skip_bullet: true do
      open_admin_calendar
      start_unavailability
      select "Unavailability", from: "event_type_select"

      expect_nobody_chosen
      click_button "Save Draft"

      expect(page).to have_css("#eventModal.show #calendar_dialog_alert",
                               text: "Select a person for the unavailability. Nothing was saved.")

      # typing now chooses nobody the field does not show
      page.driver.browser.action.send_keys("w").perform
      find("#calendar_dialog_alert .btn-close").click
      click_button "Save Draft"

      expect(page).to have_css("#calendar_dialog_alert", text: "Nothing was saved.")
      expect(StaffUnavailability.count).to eq(0)

      pick("Wanda Worker")
      click_button "Save Draft"
      expect_flash("Unavailability created for Wanda Worker.")
      expect(StaffUnavailability.pluck(:user_id)).to eq([worker.id])
    end

    it "has nobody chosen when two people were chosen before the type, and gives them back to an event",
       js: true, skip_bullet: true do
      open_admin_calendar
      start_unavailability
      pick("Ada Admin")
      pick("Wanda Worker")

      select "Unavailability", from: "event_type_select"
      expect_nobody_chosen

      select "Meeting", from: "event_type_select"
      expect_chosen("Ada Admin", "Wanda Worker")
      click_button "Save Draft"
      expect_flash("Event created successfully.")
      expect(assigned_to(Event.order(:id).last)).to contain_exactly(admin.id, worker.id)
    end
  end
end
