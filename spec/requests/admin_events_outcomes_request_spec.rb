# frozen_string_literal: true

require "rails_helper"

# What each admin calendar action stores and answers, field by field. The app's zone is Eastern; posted instants
# carry their offset, so the process's own zone does not move them.
RSpec.describe "Admin events outcomes", type: :request do
  let(:space) { create(:space) }
  let(:admin) { create(:user, :admin, booking_approval: true) }
  let(:referer) { "http://www.example.com/admin/calendar?space=1" }

  before do
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
  end

  def event_attrs(overrides = {})
    { event_type: "meeting", title: "Titled", description: "Desc", space_id: space.id,
      utc_start_time: "2027-04-01T10:00:00Z", utc_end_time: "2027-04-01T11:00:00Z" }.merge(overrides)
  end

  def event_at(title, start, **attrs)
    create(:event, space: space, title: title, start_time: start, end_time: start + 1.hour, **attrs)
  end

  describe "creating",
    mutant_expression: %w[
      Admin::EventsController#view_range_action?
      Admin::EventsController#parse_event_times
      Admin::EventsController#create Admin::EventsController#dialog_fields Admin::EventsController#event_params
      Admin::EventsController#staff_ids Admin::EventsController#refusing_invalid
    ] do
    it "stores every field the dialog sends" do
      training = create(:training)
      course = create(:course_name)
      rule = "DTSTART:20270401T100000Z\nRRULE:FREQ=WEEKLY;BYDAY=TH;COUNT=3"
      post admin_events_path,
           params: { event: event_attrs(event_type: "training", training_id: training.id, language: "French",
                                        course_name: course.id, recurrence_rule: rule) }
      expect(Event.order(:id).last).to have_attributes(
        title: "Titled", description: "Desc", event_type: "training", space_id: space.id, training_id: training.id,
        language: "French", course_name_id: course.id, created_by_id: admin.id, recurrence_rule: rule,
        start_time: Time.utc(2027, 4, 1, 10), end_time: Time.utc(2027, 4, 1, 11)
      )
    end

    it "takes the event type, the space and the times alone, with a blank rule and a blank staff list" do
      fields = event_attrs.slice(:event_type, :space_id, :utc_start_time, :utc_end_time).merge(recurrence_rule: "")
      post admin_events_path, params: { staff_select: "", event: fields }
      expect(flash[:notice]).to eq("Event created successfully.")
      created = Event.order(:id).last
      expect(created).to have_attributes(title: "Meeting", description: nil, training_id: nil, language: nil,
                                         course_name_id: nil, recurrence_rule: nil)
      expect(created.event_assignments).to be_empty
    end

    it "names the missing space and stores nothing when no space is sent" do
      expect { post admin_events_path, params: { event: event_attrs.except(:space_id) } }.not_to change(Event, :count)
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Failed to create event: Space must exist")
    end
  end

  describe "editing",
    mutant_expression: %w[
      Admin::EventsController#parse_event_times
      Admin::EventsController#save_edit
      Admin::EventsController#update_this_occurrence
      Admin::EventsController#update Admin::EventsController#keep_dialog_times? Admin::EventsController#dialog_fields
    ] do
    let(:event) { event_at("Plain", Time.utc(2027, 4, 5, 14)) }
    let(:series) do
      event_at("Series", Time.utc(2025, 5, 5, 15),
               recurrence_rule: "DTSTART:20250505T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5")
    end

    it "keeps the stored times of a one-off when the dialog did not change its time fields" do
      patch admin_event_path(event), params: { keep_series_times: "1", event: event_attrs }
      expect(event.reload).to have_attributes(title: "Titled", start_time: Time.utc(2027, 4, 5, 14),
                                              end_time: Time.utc(2027, 4, 5, 15))
    end

    it "takes the posted times of a one-off when the dialog did change them" do
      patch admin_event_path(event), params: { keep_series_times: "0", event: event_attrs }
      expect(event.reload).to have_attributes(start_time: Time.utc(2027, 4, 1, 10), end_time: Time.utc(2027, 4, 1, 11))
    end

    it "keeps the stored times of a whole series when the dialog did not change its time fields" do
      patch admin_event_path(series), params: { update_scope: "all", keep_series_times: "1",
                                                event: event_attrs(recurrence_rule: series.recurrence_rule) }
      expect(series.reload).to have_attributes(title: "Titled", start_time: Time.utc(2025, 5, 5, 15),
                                               end_time: Time.utc(2025, 5, 5, 16))
    end

    it "stores no rule for a one-off saved with an empty one" do
      patch admin_event_path(event), params: { event: event_attrs(recurrence_rule: "") }
      expect(event.reload.recurrence_rule).to be_nil
    end

    it "replaces one occurrence with its own times when the dialog did not change its time fields" do
      patch admin_event_path(series),
            params: { update_scope: "this", keep_series_times: "1",
                      event: event_attrs(utc_start_time: "2025-05-12T15:00:00Z", utc_end_time: "2025-05-12T17:30:00Z") }
      expect(Event.order(:id).last).to have_attributes(start_time: Time.utc(2025, 5, 12, 15),
                                                       end_time: Time.utc(2025, 5, 12, 16))
    end

    it "edits an event whose stored repeat rule is empty as a one-off" do
      event.update_column(:recurrence_rule, "")
      patch admin_event_path(event), params: { event: event_attrs(title: "Renamed") }
      expect(flash[:notice]).to eq("Event updated successfully.")
      expect(event.reload.title).to eq("Renamed")
    end

    it "asks for a scope before changing a series" do
      patch admin_event_path(series), params: { event: event_attrs }
      expect(flash[:alert]).to eq("Invalid update scope.")
      expect(series.reload.title).to eq("Series")
    end

    it "names the missing space and keeps the event when no space is sent" do
      patch admin_event_path(event), params: { event: event_attrs.except(:space_id) }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Failed to update event: Space must exist")
      expect(event.reload).to have_attributes(title: "Plain", space_id: space.id)
    end
  end

  describe "deleting one entry or a series",
    mutant_expression: %w[
      Admin::EventsController#delete_with_scope Admin::EventsController#remove_event
    ] do
    let!(:series) do
      event_at("Series", Time.utc(2025, 5, 5, 15),
               recurrence_rule: "DTSTART:20250505T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5")
    end

    it "deletes a one-off, says so and asks Google to remove its copy" do
      one_off = event_at("Once", Time.utc(2027, 4, 5, 14), google_event_id: "g9")
      delete delete_with_scope_admin_event_path(one_off)
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:notice]).to eq("Event deleted.")
      expect(Event.exists?(one_off.id)).to be(false)
      expect(GoogleCalendar::EventDeleteJob).to have_been_enqueued.with("g9", anything, one_off.id)
    end

    it "deletes the whole series for the scope 'all'" do
      delete delete_with_scope_admin_event_path(series), params: { scope: "all" }
      expect(flash[:notice]).to eq("Event series deleted.")
      expect(Event.exists?(series.id)).to be(false)
    end

    it "names an unknown scope and keeps the series" do
      delete delete_with_scope_admin_event_path(series), params: { scope: "bogus" }
      expect(flash[:alert]).to eq("Invalid delete scope: bogus")
      expect(Event.exists?(series.id)).to be(true)
    end

    it "keeps the series when no scope is sent" do
      delete delete_with_scope_admin_event_path(series)
      expect(flash[:alert]).to eq("Invalid delete scope: ")
      expect(Event.exists?(series.id)).to be(true)
    end
  end

  describe "deleting the drafts of the shown range",
    mutant_expression: %w[
      Admin::EventsController#delete_drafts Admin::EventsController#parse_view_range
      Admin::EventsController#shown_starts
      Admin::EventsController#parse_view_time Admin::EventsController#view_range_action?
    ] do
    let(:from) { Time.utc(2027, 4, 1, 4) }
    let(:to) { Time.utc(2027, 4, 8, 4) }
    let(:range) { { space_id: space.id, view_start_date: from.iso8601, view_end_date: to.iso8601 } }

    def draft_at(title, start) = event_at(title, start, draft: true)

    # Each destroyed draft reads its assignments, a query per row that Bullet would raise on.
    it "deletes the drafts that start in the range shown, and no other", bullet: false do
      draft_at("Before", from - 1.second)
      draft_at("First", from)
      draft_at("Last", to - 1.second)
      draft_at("After", to + 1.second)
      delete delete_drafts_admin_events_path, params: range
      expect(Event.where(space: space).pluck(:title)).to match_array(%w[Before After])
      expect(flash[:notice])
        .to eq("2 draft event(s) deleted. Any recurring events were untouched and must be deleted separately.")
      expect(response).to redirect_to(admin_calendar_index_path)
    end

    it "reads dates without an offset in the app's zone" do
      draft = draft_at("The evening before", Time.utc(2027, 4, 1, 3))
      delete delete_drafts_admin_events_path,
             params: { space_id: space.id, view_start_date: "2027-04-01", view_end_date: "2027-04-08" }
      expect(Event.exists?(draft.id)).to be(true)
    end

    it "goes back to the page it came from" do
      delete delete_drafts_admin_events_path, params: range, headers: { "HTTP_REFERER" => referer }
      expect(response).to redirect_to(referer)
    end

    it "asks for the space and goes to the calendar when none is sent" do
      draft = draft_at("Kept", from)
      delete delete_drafts_admin_events_path, params: range.except(:space_id)
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Space ID is required.")
      expect(Event.exists?(draft.id)).to be(true)
    end

    it "asks for the dates when one is not on the calendar" do
      draft = draft_at("Kept", from)
      delete delete_drafts_admin_events_path, params: range.merge(view_end_date: "2027-13-45")
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Start and end dates are required.")
      expect(Event.exists?(draft.id)).to be(true)
    end

    it "goes to the calendar when a draft cannot be deleted" do
      draft = draft_at("Held", from)
      connection = ActiveRecord::Base.connection
      connection.execute("CREATE TABLE draft_holds (event_id bigint NOT NULL REFERENCES events (id))")
      connection.execute("INSERT INTO draft_holds (event_id) VALUES (#{Integer(draft.id)})")
      delete delete_drafts_admin_events_path, params: range
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq(I18n.t("errors.admin.events.not_deleted"))
      expect(Event.exists?(draft.id)).to be(true)
    end
  end

  describe "publishing the shown range",
    mutant_expression: %w[
      Admin::EventsController#publish_range Admin::EventsController#publish_range_alert
      Admin::EventsController#publish_failure
    ] do
    it "goes to the calendar and names the draft it could not publish" do
      event_at("Lesson", Time.utc(2027, 4, 5, 14), event_type: "training", draft: true)
      patch publish_admin_events_path,
            params: { space_id: space.id, view_start_date: "2027-04-01", view_end_date: "2027-04-08" }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to include("Lesson (Training This field is required.)")
    end
  end

  describe "copying published events",
    mutant_expression: %w[
      Admin::EventsController#copy Admin::EventsController#copy_dates Admin::EventsController#parse_copy_date
      Admin::EventsController#copy_published_events Admin::EventsController#copy_event_as_draft
    ] do
    let(:form) { { space_id: space.id, source_range: "2027-04-05 to 2027-04-11", target_date: "2027-05-03" } }

    def copies = Event.where(draft: true).order(:start_time)

    %i[space_id source_range target_date].each do |field|
      it "asks for every field and copies nothing when #{field} is blank or absent" do
        event_at("Source", Time.utc(2027, 4, 5, 14))
        [form.merge(field => ""), form.except(field)].each do |params|
          post copy_admin_events_path, params: params
          expect(response).to redirect_to(admin_calendar_index_path)
          expect(flash[:alert]).to eq("Please fill out all fields before copying.")
        end
        expect(copies).to be_empty
      end
    end

    it "goes back to the page it came from, whatever the answer" do
      [form.except(:space_id), form.merge(target_date: "soon"), form].each do |params|
        post copy_admin_events_path, params: params, headers: { "HTTP_REFERER" => referer }
        expect(response).to redirect_to(referer)
      end
    end

    it "goes to the calendar when a date cannot be read or a copy cannot be saved" do
      post copy_admin_events_path, params: form.merge(target_date: "2027-13-45")
      expect(response).to redirect_to(admin_calendar_index_path)

      # A stored row the model would refuse today, so its copy cannot be saved.
      event_at("Backwards", Time.utc(2027, 4, 5, 14)).update_columns(end_time: Time.utc(2027, 4, 5, 13))
      post copy_admin_events_path, params: form
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to start_with("No events were copied.")
      expect(copies).to be_empty
    end

    it "copies from the first midnight to the last, each to the same day of the target week" do
      event_at("Too early", Time.utc(2027, 4, 5, 3, 30))
      event_at("First", Time.utc(2027, 4, 5, 4, 0))
      event_at("Last", Time.utc(2027, 4, 12, 3, 30))
      event_at("Too late", Time.utc(2027, 4, 12, 4, 0))
      create(:event, start_time: Time.utc(2027, 4, 7, 14), end_time: Time.utc(2027, 4, 7, 15))
      post copy_admin_events_path, params: form
      expect(copies.map { |copy| [copy.title, copy.start_time] })
        .to eq([["First", Time.utc(2027, 5, 3, 4, 0)], ["Last", Time.utc(2027, 5, 10, 3, 30)]])
      expect(flash[:notice]).to eq("2 published event(s) copied to 2027-05-03. Recurring events were skipped.")
      expect(response).to redirect_to(admin_calendar_index_path)
    end

    it "keeps the time to the fraction of a second and the length" do
      start = Time.utc(2027, 4, 7, 14, 17, 33.5r)
      create(:event, space: space, start_time: start, end_time: start + 95.minutes)
      post copy_admin_events_path, params: form
      expect(copies.sole).to have_attributes(start_time: Time.utc(2027, 5, 5, 14, 17, 33.5r),
                                             end_time: Time.utc(2027, 5, 5, 15, 52, 33.5r))
    end

    it "copies an event whose stored repeat rule is empty" do
      event_at("Empty rule", Time.utc(2027, 4, 7, 14)).update_column(:recurrence_rule, "")
      post copy_admin_events_path, params: form
      expect(copies.pluck(:title)).to eq(["Empty rule"])
    end

    it "copies the people in the order they were assigned, without an account that is deleted" do
      first, deleted, last = create_list(:user, 3, :staff)
      source = event_at("Staffed", Time.utc(2027, 4, 7, 14))
      [last, deleted, first].each { |user| create(:event_assignment, event: source, user: user) }
      deleted.update_columns(deleted: true)
      post copy_admin_events_path, params: form
      expect(copies.sole.event_assignments.order(:id).pluck(:user_id)).to eq([last.id, first.id])
    end

    it "gives the copied assignments their own creation time" do
      staff = create(:user, :staff)
      source = event_at("Staffed", Time.utc(2027, 4, 7, 14))
      long_ago = Time.utc(2020, 1, 1)
      create(:event_assignment, event: source, user: staff, created_at: long_ago, updated_at: long_ago)
      post copy_admin_events_path, params: form
      assignment = copies.sole.event_assignments.sole
      expect(assignment.user_id).to eq(staff.id)
      expect([assignment.created_at, assignment.updated_at]).to all(be_within(1.minute).of(Time.current))
    end
  end
end
