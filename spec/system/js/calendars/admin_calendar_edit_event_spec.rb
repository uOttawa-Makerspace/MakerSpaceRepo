# frozen_string_literal: true

require "rails_helper"

# Clicking an event on the admin calendar opens the same modal in edit mode
# (calendar_helper.js eventClick): the form is filled from the event, the save
# button becomes "Update", and the publish and delete buttons appear.

RSpec.describe "Admin calendar: editing and deleting events", type: :system do
  include ActiveSupport::Testing::TimeHelpers

  let!(:space) { create(:space, name: "Calendar Lab") }
  let!(:admin) { create(:user, :admin, name: "Ada Admin", space_id: space.id) }
  let!(:worker) { create(:user, :staff, name: "Wanda Worker", space_id: space.id) }
  let(:eastern) { Time.zone }

  before do
    create(:staff_space, user: admin, space: space)
    create(:staff_space, user: worker, space: space, color: "#cc3300")
  end

  around { |ex| travel_to(Time.zone.local(2027, 3, 16, 12)) { ex.run } }

  let!(:single) do
    create(:event, space: space, title: "Team sync", event_type: "meeting", draft: false,
                   description: "Weekly catch-up",
                   start_time: eastern.local(2027, 3, 16, 10), end_time: eastern.local(2027, 3, 16, 11))
  end

  def open_admin_calendar
    log_in_as(admin, to: admin_calendar_index_path(date: CalendarJsHelpers::WEEK_DAY))
    expect(page).to have_css("#calendar .fc-toolbar-title", text: "Mar 14 – 20, 2027")
    wait_for_admin_calendar_scripts
  end

  def open_event(title, index: 0)
    expect(page).to have_css(".fc-timegrid-event", text: title, visible: :all)
    page.all(".fc-timegrid-event", text: title, visible: :all)[index].click
    expect(page).to have_css("#eventModal[data-shown='true']")
  end

  def create_series(title: "Open lab", rule: "DTSTART:20270315T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO,WE;UNTIL=20270331T235959Z")
    create(:event, space: space, title: title, event_type: "other", draft: false,
                   start_time: eastern.local(2027, 3, 15, 10), end_time: eastern.local(2027, 3, 15, 11),
                   recurrence_rule: rule)
  end

  describe "a staff member's unavailabilities" do
    it "opens the edit dialog for a stored one and nothing for one from their external calendar", js: true, skip_bullet: true do
      create(:staff_unavailability, user: worker, title: "Class", start_time: eastern.local(2027, 3, 17, 13), end_time: eastern.local(2027, 3, 17, 14))
      ics = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN", "BEGIN:VEVENT", "UID:dentist@ics.test", "DTSTAMP:20270101T000000Z",
             "DTSTART:20270318T170000Z", "DTEND:20270318T180000Z", "SUMMARY:Dentist", "END:VEVENT", "END:VCALENDAR"].join("\r\n")
      stub_request(:get, "https://calendar.example/wanda.ics").to_return(status: 200, body: ics)
      StaffExternalUnavailability.create!(user: worker, ics_url: "https://calendar.example/wanda.ics")
      open_admin_calendar

      expect(page).to have_css(".fc-timegrid-event", text: "Wanda Worker - Dentist", visible: :all)
      page.find(".fc-timegrid-event", text: "Wanda Worker - Dentist", visible: :all).click
      # the click handler runs at once: the dialog was not set up for editing
      expect(page).to have_css("#eventModalLabel", text: "Add Event", visible: :all)
      expect(page).to have_no_css("#eventModal.show", visible: :all)

      open_event("Wanda Worker - Class")
      expect(page).to have_css("#eventModalLabel", text: "Edit Unavailability")
    end
  end

  describe "a single event" do
    it "fills the modal from the event and switches it to edit mode", js: true, skip_bullet: true do
      create(:event_assignment, event: single, user: worker)
      open_admin_calendar
      open_event("Team sync")

      expect(page).to have_css("#eventModalLabel", text: "Edit Event")
      expect(find("#title", visible: :all).value).to eq("Team sync")
      expect(find("#description", visible: :all).value).to eq("Weekly catch-up")
      expect(find("#event_type_select").value).to eq("meeting")
      expect(find("#save_button").value).to eq("Update")
      expect(find("#eventForm", visible: :all)[:action]).to end_with("/admin/events/#{single.id}")
      expect(find("#eventForm input[name=_method]", visible: :all).value).to eq("patch")
      expect(field_value("start_time_field")).to eq(toronto_field(single.start_time))
      expect(field_value("end_time_field")).to eq(toronto_field(single.end_time))
      expect(page).to have_css("#staff_select + .ts-wrapper .item", text: "Wanda Worker")
      expect(page).to have_css("#publish_and_delete_forms", visible: :visible)
      expect(page).to have_css("#delete_single_form", visible: :all)
      expect(page).to have_css("#delete_following_form", visible: :hidden)
      expect(page).to have_css("#delete_all_form", visible: :hidden)
      expect(page).to have_css("#publish_form", visible: :hidden)
    end

    it "keeps the pencil mark out of the title field of a draft and offers to publish it", js: true, skip_bullet: true do
      single.update!(draft: true)
      open_admin_calendar
      open_event("Team sync")

      expect(find("#title", visible: :all).value).to eq("Team sync")
      expect(page).to have_css("#publish_form", visible: :visible)
      expect(find("#publish_form", visible: :all)[:action]).to end_with("/admin/events/#{single.id}/publish")
    end

    it "publishes a draft from the modal", js: true, skip_bullet: true do
      single.update!(draft: true)
      open_admin_calendar
      open_event("Team sync")
      click_button "Publish"

      expect_flash("Event published successfully.")
      expect(single.reload.draft).to be(false)
    end

    it "offers to unpublish a published event and not a draft", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Team sync")
      expect(page).to have_css("#unpublish_form", visible: :visible)
      expect(find("#unpublish_form", visible: :all)[:action]).to end_with("/admin/events/#{single.id}/publication")
      expect(page).to have_button("Unpublish")
    end

    it "keeps the event published when the unpublish confirmation is refused", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Team sync")
      dismiss_confirm_click "Unpublish", "Unpublish this event?"

      expect(single.reload.draft).to be(false)
      expect(page).to have_css("#eventModal[data-shown=true]")
    end

    it "unpublishes a published event from the modal and shows it as a draft", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Team sync")
      accept_confirm_click "Unpublish", /Unpublish this event\?.*whole series/

      expect_flash("Event unpublished successfully.")
      expect(single.reload.draft).to be(true)
      wait_for_admin_calendar_scripts
      open_event("Team sync")
      expect(page).to have_css("#publish_form", visible: :visible)
      expect(page).to have_css("#unpublish_form", visible: :hidden)
    end

    it "saves changes to the title, the type and the assigned staff", js: true, skip_bullet: true do
      create(:event_assignment, event: single, user: worker)
      open_admin_calendar
      open_event("Team sync")
      open_custom_values
      fill_in "title", with: "Team retro"
      select "Other", from: "event_type_select"
      find("#staff_select + .ts-wrapper .item", text: "Wanda Worker").find(".remove").click
      find("#staff_select + .ts-wrapper .ts-control").click
      find(".ts-dropdown .option", text: "Ada Admin").click
      click_button "Update"

      expect_flash("Event updated successfully.")
      expect_saved_in_place
      expect(page).to have_css(".fc-timegrid-event", text: "Team retro", visible: :all)
      single.reload
      expect(single.title).to eq("Team retro")
      expect(single.event_type).to eq("other")
      expect(single.users).to contain_exactly(admin)
    end

    it "keeps the dialog open with what was typed and the alert when the server refuses the update", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Team sync")
      open_custom_values
      fill_in "title", with: "Team retro"
      select "Weekly", from: "recurrence_frequency"
      uncheck "day_TU"
      click_button "Update"

      expect(page).to have_css("#eventModal.show #calendar_dialog_alert", text: "Failed to update event")
      expect(page).to have_no_css("#flash", text: "Failed to update event")
      expect(find("#title", visible: :all).value).to eq("Team retro")
      expect(page).to have_select("recurrence_frequency", selected: "Weekly")
      expect(page.evaluate_script("window.sameDocument")).to be(true)
      expect(single.reload.title).to eq("Team sync")
      expect(single.recurrence_rule).to be_nil
    end

    it "keeps the dialog open and says so when the event was deleted meanwhile", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Team sync")
      open_custom_values
      fill_in "title", with: "Team retro"
      single.destroy!
      click_button "Update"

      expect(page).to have_css("#eventModal.show #calendar_dialog_alert", text: "That entry is no longer there")
      expect(find("#title", visible: :all).value).to eq("Team retro")
    end

    it "moves the event when the times are changed", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Team sync")
      fill_datetime("start_time_field", "2027-03-18T15:00")
      fill_datetime("end_time_field", "2027-03-18T16:00")
      click_button "Update"

      expect_flash("Event updated successfully.")
      expect(single.reload.start_time).to eq(toronto_utc("2027-03-18T15:00"))
      expect(single.end_time).to eq(toronto_utc("2027-03-18T16:00"))
    end

    it "shows an all-day event with the end field locked", js: true, skip_bullet: true do
      single.update!(title: "Closed", start_time: eastern.local(2027, 3, 17, 0), end_time: eastern.local(2027, 3, 18, 0))
      open_admin_calendar
      expect(page).to have_css(".fc-daygrid-event", text: "Closed", visible: :all)
      find(".fc-daygrid-event", text: "Closed", visible: :all).click
      expect(page).to have_css("#eventModal[data-shown='true']")

      expect(page).to have_checked_field("all_day_checkbox")
      expect(page).to have_field("end_time_field", disabled: true)
    end

    it "deletes an event that does not repeat", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Team sync")
      click_button "Delete"
      click_button "This event"

      expect_flash("Event deleted.")
      expect_saved_in_place
      expect(page).to have_no_css(".fc-timegrid-event", text: "Team sync", visible: :all)
      expect(Event.exists?(single.id)).to be(false)
    end
  end

  describe "a repeating event" do
    it "restores the repeat rule, its weekdays and its end date", js: true, skip_bullet: true do
      create_series
      open_admin_calendar
      open_event("Open lab", index: 1)

      expect(find("#recurrence_frequency", visible: :all).value).to eq("WEEKLY")
      expect(page).to have_css("#weekly_options", visible: :visible)
      expect(page).to have_checked_field("day_MO", visible: :all)
      expect(page).to have_checked_field("day_WE", visible: :all)
      expect(page).to have_unchecked_field("day_TU", visible: :all)
      expect(field_value("recurrence_until")).to eq("2027-03-31")
      expect(field_value("recurrence_rule_field")).to include("FREQ=WEEKLY")
    end

    it "clears the end date and weekdays of the previous series when a series without an end is opened next", js: true, skip_bullet: true do
      create_series
      create_series(title: "Night lab", rule: "DTSTART:20270316T200000Z\nRRULE:FREQ=DAILY")
      open_admin_calendar
      open_event("Open lab", index: 1)
      expect(field_value("recurrence_until")).to eq("2027-03-31")
      within("#eventModal") { accept_confirm_click "Cancel" }
      expect(page).to have_no_css("#eventModal.show", visible: :all)
      open_event("Night lab", index: 1)

      expect(find("#recurrence_frequency", visible: :all).value).to eq("DAILY")
      expect(field_value("recurrence_until")).to eq("")
      expect(page).to have_unchecked_field("day_MO", visible: :all)
      expect(field_value("recurrence_rule_field")).not_to include("UNTIL")
    end

    it "moves the save button into the scope menu and offers all three delete choices", js: true, skip_bullet: true do
      create_series
      open_admin_calendar
      open_event("Open lab", index: 1)

      expect(page).to have_css("#update_dropdown", visible: :visible)
      expect(page).to have_css("#dropdown_save_button_container #save_button", visible: :all)
      expect(find("#save_button", visible: :all).value).to eq("Update")
      click_button "Delete"
      expect(page).to have_button("This event")
      expect(page).to have_button("This and following events")
      expect(page).to have_button("All events")
    end

    it "updates only the clicked occurrence by default, leaving a separate event", js: true, skip_bullet: true do
      series = create_series
      open_admin_calendar
      open_event("Open lab", index: 1)
      open_custom_values
      fill_in "title", with: "Open lab (special)"
      find("#update_dropdown > button").click
      expect(page).to have_checked_field("update_this")
      click_button "Update"

      expect_flash("This day was changed and is now a draft: staff, the public calendar and Google do not show it until it is published.")
      expect(Event.where(title: "Open lab (special)").count).to eq(1)
      expect(series.reload.title).to eq("Open lab")
      expect(series.recurrence_rule).to include("EXDATE")
    end

    it "updates every occurrence when 'Update all events' is chosen", js: true, skip_bullet: true do
      series = create_series
      open_admin_calendar
      open_event("Open lab", index: 1)
      open_custom_values
      fill_in "title", with: "Open lab (all)"
      find("#update_dropdown > button").click
      choose "update_all"
      click_button "Update"

      expect_flash("Event updated successfully.")
      expect(series.reload.title).to eq("Open lab (all)")
      expect(Event.count).to eq(2)
    end

    # The series had its Wednesday occurrence deleted and was then cut at the next Monday. The form writes the same
    # end as the cut did, so the rule counts as unchanged and the deleted day stays deleted.
    it "keeps a deleted day deleted when 'Update all events' renames a cut series", js: true, skip_bullet: true do
      series = create_series
      rule = ->(text) { RecurrenceRule.new(text, series.start_time) }
      deleted = rule.call(series.recurrence_rule).without_occurrence(eastern.local(2027, 3, 17, 10))
      series.update!(recurrence_rule: rule.call(deleted).ending_before(eastern.local(2027, 3, 22, 10)))
      cut = series.recurrence_rule
      open_admin_calendar
      open_event("Open lab")
      open_custom_values
      fill_in "title", with: "Open lab (all)"
      find("#update_dropdown > button").click
      choose "update_all"
      click_button "Update"

      expect_flash("Event updated successfully.")
      expect(series.reload.recurrence_rule).to eq(cut)
      expect(cut).to include("UNTIL=20270322T035959Z", "EXDATE:20270317T140000Z")
      expect(page).to have_css(".fc-timegrid-event", text: "Open lab (all)", count: 1, visible: :all)
    end

    it "keeps the stored repeat of a series cut the old way when it is renamed", js: true, skip_bullet: true do
      series = create_series
      rule = RecurrenceRule.new(series.recurrence_rule, series.start_time)
      deleted = rule.without_occurrence(eastern.local(2027, 3, 17, 10))
      series.update!(recurrence_rule: deleted.sub(/UNTIL=[\dTZ]+/, "UNTIL=20270321T140000Z"))
      stored = series.recurrence_rule
      open_admin_calendar
      open_event("Open lab")
      open_custom_values
      fill_in "title", with: "Open lab (all)"
      find("#update_dropdown > button").click
      choose "update_all"
      click_button "Update"

      expect_flash("Event updated successfully.")
      expect(series.reload.recurrence_rule).to eq(stored)
      expect(stored).to include("UNTIL=20270321T140000Z", "EXDATE:20270317T140000Z")
      expect(page).to have_css(".fc-timegrid-event", text: "Open lab (all)", count: 1, visible: :all)
    end

    it "unpublishes the whole series from one occurrence", js: true, skip_bullet: true do
      series = create_series
      open_admin_calendar
      open_event("Open lab", index: 1)
      accept_confirm_click "Unpublish", /whole series/

      expect_flash("Event unpublished successfully.")
      expect(series.reload.draft).to be(true)
      expect(Event.where(title: "Open lab").count).to eq(1)
    end

    it "removes one occurrence by excluding its date", js: true, browser_zone: "America/Toronto", skip_bullet: true do
      series = create_series
      open_admin_calendar
      open_event("Open lab", index: 1)
      click_button "Delete"
      click_button "This event"

      expect_flash("This occurrence deleted.")
      expect_saved_in_place
      # the excluded instant is the occurrence itself (14:00Z)
      expect(series.reload.recurrence_rule).to include("EXDATE:20270317T140000Z")
      expect(page).to have_css(".fc-timegrid-event", text: "Open lab", count: 1, visible: :all)
    end

    it "ends the series with the day before for 'This and following events'", js: true, browser_zone: "America/Toronto",
                                                                              skip_bullet: true do
      series = create_series
      open_admin_calendar
      open_event("Open lab", index: 1)
      click_button "Delete"
      click_button "This and following events"

      expect_flash("This and following deleted.")
      expect(series.reload.recurrence_rule).to include("UNTIL=20270317T035959Z")
    end

    it "deletes the whole series when 'All events' is chosen", js: true, skip_bullet: true do
      series = create_series
      open_admin_calendar
      open_event("Open lab", index: 1)
      click_button "Delete"
      click_button "All events"

      expect_flash("Event series deleted.")
      expect_saved_in_place
      expect(page).to have_no_css(".fc-timegrid-event", text: "Open lab", visible: :all)
      expect(Event.exists?(series.id)).to be(false)
    end
  end

  describe "with the browser clock in Tokyo", browser_zone: "Asia/Tokyo" do
    it "shows the event at its Toronto times", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Team sync")

      expect(field_value("start_time_field")).to eq("2027-03-16T10:00")
      expect(field_value("end_time_field")).to eq("2027-03-16T11:00")
    end

    it "removes one occurrence by its own instant", js: true, skip_bullet: true do
      series = create_series
      open_admin_calendar
      open_event("Open lab", index: 1)
      click_button "Delete"
      click_button "This event"

      expect_flash("This occurrence deleted.")
      expect(series.reload.recurrence_rule).to include("EXDATE:20270317T140000Z")
    end
  end

  describe "a staff unavailability shown on the admin calendar" do
    let!(:unavail) do
      create(:staff_unavailability, user: worker, title: "Lecture", description: "Calculus",
                                    start_time: eastern.local(2027, 3, 17, 13), end_time: eastern.local(2027, 3, 17, 15))
    end

    it "opens in the unavailability form with the type locked and the owner as the only staff", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Lecture")

      expect(page).to have_css("#eventModalLabel", text: "Edit Unavailability")
      expect(find("#event_type_select").value).to eq("unavailability")
      expect(page).to have_field("event_type_select", disabled: true)
      expect(page).to have_css(".lock-indicator", text: "Unavailability type cannot be changed")
      expect(find("#eventForm", visible: :all)[:action]).to end_with("/staff/unavailabilities/#{unavail.id}")
      expect(page).to have_css("#staff_select + .ts-wrapper .item", text: "Wanda Worker")
      expect(find("#staff_select", visible: :all)[:name]).to eq("staff_unavailability[user_id]")
      expect(find("#title", visible: :all)[:name]).to eq("staff_unavailability[title]")
      expect(page).to have_css("#publish_form", visible: :hidden)
      expect(find("#delete_single_form", visible: :all)[:action]).to end_with("/staff/unavailabilities/#{unavail.id}/delete_with_scope")
    end

    # Saving logs an uncaught TypeError from the staff select (an option without its unavailable dates); the save still goes through.
    it "saves a change to its description through the unavailability endpoint", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Lecture")
      open_custom_values
      fill_in "description", with: "Calculus tutorial"
      click_button "Update"

      wait_until("expected: unavail.reload.description == \"Calculus tutorial\"") { unavail.reload.description == "Calculus tutorial" }
      expect(unavail.reload.description).to eq("Calculus tutorial")
    end

    it "fills the title field with the stored title and keeps it unchanged when saved", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Lecture")
      expect(find("#title", visible: :all).value).to eq("Lecture")
      open_custom_values
      fill_in "description", with: "Calculus tutorial"
      click_button "Update"

      wait_until("expected: unavail.reload.description == \"Calculus tutorial\"") { unavail.reload.description == "Calculus tutorial" }
      expect(unavail.reload.title).to eq("Lecture")
    end

    it "leaves the title field empty for an unavailability without a title and does not save the label as its title", js: true, skip_bullet: true do
      unavail.update_columns(title: nil)
      open_admin_calendar
      expect(page).to have_css(".fc-timegrid-event", text: "Wanda Worker", visible: :all)
      page.all(".fc-timegrid-event", text: "Wanda Worker", visible: :all).first.click
      expect(page).to have_css("#eventModal[data-shown='true']")
      expect(find("#title", visible: :all).value).to eq("")
      open_custom_values
      fill_in "description", with: "Calculus tutorial"
      click_button "Update"

      wait_until("expected: unavail.reload.description == \"Calculus tutorial\"") { unavail.reload.description == "Calculus tutorial" }
      expect(unavail.reload.title).not_to include("🚫")
    end

    it "deletes it from the modal", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Lecture")
      click_button "Delete"
      click_button "This event"

      expect_flash("Unavailability deleted.")
      expect_saved_in_place
      expect(page).to have_no_css(".fc-event", text: "Lecture", visible: :all)
      expect(StaffUnavailability.exists?(unavail.id)).to be(false)
    end
  end

  describe "choosing a type while editing" do
    it "switches the form fields to the unavailability names when Unavailability is chosen", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Team sync")
      select "Unavailability", from: "event_type_select"

      expect(find("#title", visible: :all)[:name]).to eq("staff_unavailability[title]")
      expect(find("#staff_select", visible: :all)[:name]).to eq("staff_unavailability[user_id]")
      expect(find("#eventForm", visible: :all)[:action]).to end_with("/admin/events/#{single.id}")
    end

    it "shows the training fields when Training is chosen and hides them for another type", js: true, skip_bullet: true do
      open_admin_calendar
      open_event("Team sync")
      select "Training", from: "event_type_select"
      expect(page).to have_css("#training-fields", visible: :visible)
      select "Shift", from: "event_type_select"
      expect(page).to have_css("#training-fields", visible: :hidden)
    end
  end

  describe "a training event" do
    it "fills in the training, language and course", js: true, skip_bullet: true do
      training = create(:training, name_en: "Laser safety")
      create(:spaces_training, space: space, training: training) if FactoryBot.factories.registered?(:spaces_training)
      course = create(:course_name, name: "GNG1103")
      event = create(:event, :training, space: space, training: training, course_name: course, language: "en",
                                        title: "Laser night", draft: false,
                                        start_time: eastern.local(2027, 3, 17, 18), end_time: eastern.local(2027, 3, 17, 19))
      open_admin_calendar
      open_event("Laser night")

      expect(page).to have_css("#training-fields", visible: :visible)
      expect(find("#language_select", visible: :all).value).to eq("en")
      expect(find("#course_select", visible: :all).value).to eq(course.id.to_s)
      expect(event.reload.training_id).to eq(training.id)
    end
  end
end
