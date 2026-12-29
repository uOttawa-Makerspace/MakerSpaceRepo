# frozen_string_literal: true

require "rails_helper"

# Each admin calendar write that touches an event and its staff, its series or its drafts either commits all of
# it or none of it, and queues the Google jobs only for what was saved or deleted. A staff id that is not a user
# is the real refusal for the staff writes; a row that refers to a draft is the real refusal for deleting it.
RSpec.describe "Admin events are written all or nothing", type: :request do
  let(:space) { create(:space) }
  let(:admin) { create(:user, :admin, booking_approval: true) }
  let(:series_rule) { "DTSTART:20250505T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5" }
  let(:unknown_user_id) { User.maximum(:id).to_i + 1000 }

  before do
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    allow(Google::Apis::CalendarV3::CalendarService).to receive(:new).and_raise("Google must not be called")
  end

  def event_attrs(overrides = {})
    { event_type: "meeting", title: "Titled", description: "Desc", space_id: space.id,
      utc_start_time: "2027-04-01 10:00", utc_end_time: "2027-04-01 11:00" }.merge(overrides)
  end

  # A new event is a draft unless the form says otherwise, and drafts are never pushed.
  def create_events_as_published
    allow(Event).to receive(:new).and_wrap_original do |original, *args|
      original.call(*args).tap { |event| event.draft = false }
    end
  end

  def jobs_of(klass) = ActiveJob::Base.queue_adapter.enqueued_jobs.select { |job| job[:job] == klass }

  def create_series(**attrs)
    create(:event, space: space, recurrence_rule: series_rule, google_event_id: "g1",
                   start_time: Time.utc(2025, 5, 5, 15), end_time: Time.utc(2025, 5, 5, 16), **attrs)
  end

  describe "creating an event" do
    before { create_events_as_published }

    it "saves the event with its staff and queues one push" do
      staff = create_list(:user, 2, :staff)
      expect { post admin_events_path, params: { event: event_attrs, staff_select: staff.map(&:id) } }
        .to change(Event, :count).by(1).and change(EventAssignment, :count).by(2)
      event = Event.order(:id).last
      expect(event.event_assignments.pluck(:user_id)).to match_array(staff.map(&:id))
      expect(flash[:notice]).to eq("Event created successfully.")
      expect(GoogleCalendar::EventPushJob).to have_been_enqueued.with(event.id).exactly(:once)
      expect(jobs_of(GoogleCalendar::EventPushJob).size).to eq(1)
    end

    it "saves nothing and queues nothing when one of the staff cannot be assigned" do
      staff = create(:user, :staff)
      expect do
        post admin_events_path, params: { event: event_attrs, staff_select: [staff.id, unknown_user_id] }
      end.to not_change(Event, :count).and not_change(EventAssignment, :count)
      expect(flash[:alert]).to eq("Failed to create event: User must exist")
      expect(jobs_of(GoogleCalendar::EventPushJob)).to be_empty
      expect(GoogleCalendar::PendingChange.count).to eq(0)
    end
  end

  describe "editing an event" do
    let(:old_staff) { create(:user, :staff) }
    let(:event) { create(:event, space: space, title: "Old", google_event_id: "g1") }

    before { create(:event_assignment, event: event, user: old_staff) }

    it "changes the staff and queues one push" do
      new_staff = create(:user, :staff)
      patch admin_event_path(event),
            params: { event: event_attrs(title: "New"), staff_select: [new_staff.id], shown_staff: ["", old_staff.id] }
      expect(flash[:notice]).to eq("Event updated successfully.")
      expect(event.reload.title).to eq("New")
      expect(event.event_assignments.pluck(:user_id)).to eq([new_staff.id])
      expect(GoogleCalendar::EventPushJob).to have_been_enqueued.with(event.id).exactly(:once)
    end

    it "changes nothing and queues nothing when a new staff member cannot be assigned" do
      patch admin_event_path(event), params: { event: event_attrs(title: "New"), staff_select: [unknown_user_id],
                                               shown_staff: ["", old_staff.id] }
      expect(flash[:alert]).to eq("Failed to update event: User must exist")
      expect(event.reload.title).to eq("Old")
      expect(event.event_assignments.pluck(:user_id)).to eq([old_staff.id])
      expect(jobs_of(GoogleCalendar::EventPushJob)).to be_empty
    end

    it "does the same for the whole series" do
      series = create_series(title: "Series")
      create(:event_assignment, event: series, user: old_staff)
      patch admin_event_path(series), params: { update_scope: "all", staff_select: [unknown_user_id],
                                                shown_staff: ["", old_staff.id],
                                                event: event_attrs(title: "New", recurrence_rule: series_rule) }
      expect(flash[:alert]).to eq("Failed to update event: User must exist")
      expect(series.reload.title).to eq("Series")
      expect(series.event_assignments.pluck(:user_id)).to eq([old_staff.id])
      expect(jobs_of(GoogleCalendar::EventPushJob)).to be_empty
    end
  end

  describe "editing one occurrence of a series",
    mutant_expression: %w[
      Admin::EventsController#update
      Admin::EventsController#update_this_occurrence
      Admin::EventsController#split_off
      Admin::EventsController#series_rule
      Admin::EventsController#refusing_invalid
    ] do
    let(:occurrence_attrs) { event_attrs(utc_start_time: "2025-05-12 17:00", utc_end_time: "2025-05-12 18:00") }

    before { create_events_as_published }

    it "ends the series at the occurrence, creates the replacement with its staff and queues both pushes" do
      series = create_series
      staff = create(:user, :staff)
      patch admin_event_path(series),
            params: { update_scope: "this", staff_select: [staff.id], event: occurrence_attrs }
      replacement = Event.order(:id).last
      expect(flash[:notice]).to eq("This event occurrence updated successfully.")
      expect(series.reload.recurrence_rule).to eq("#{series_rule}\nEXDATE:20250512T150000Z")
      expect(replacement.event_assignments.pluck(:user_id)).to eq([staff.id])
      expect(GoogleCalendar::EventPushJob).to have_been_enqueued.with(series.id).exactly(:once)
      expect(GoogleCalendar::EventPushJob).to have_been_enqueued.with(replacement.id).exactly(:once)
      expect(jobs_of(GoogleCalendar::EventPushJob).size).to eq(2)
    end

    it "leaves the series and the events as they were when the staff cannot be assigned" do
      series = create_series
      patch admin_event_path(series),
            params: { update_scope: "this", staff_select: [unknown_user_id], event: occurrence_attrs }
      expect(flash[:alert]).to eq("Failed to update event: User must exist")
      expect(series.reload.recurrence_rule).to eq(series_rule)
      expect(series.updated_by_id).to be_nil
      expect(Event.count).to eq(1)
      expect(EventAssignment.count).to eq(0)
      expect(jobs_of(GoogleCalendar::EventPushJob)).to be_empty
    end

    it "answers 422 and changes nothing when the replacement is not valid" do
      series = create_series
      patch admin_event_path(series),
            params: { update_scope: "this", event: occurrence_attrs.merge(utc_start_time: "2025-05-12 19:00") }
      expect(response).to have_http_status(:unprocessable_content)
      expect(series.reload.recurrence_rule).to eq(series_rule)
      expect(Event.count).to eq(1)
      expect(jobs_of(GoogleCalendar::EventPushJob)).to be_empty
    end
  end

  describe "deleting drafts" do
    let(:range) { { space_id: space.id, view_start_date: "2027-03-31", view_end_date: "2027-04-02" } }
    let(:removal_calendar) { GoogleCalendar::EventPublisher.calendar_id_for(space) }
    let!(:first) { create(:event, :draft, space: space, google_event_id: "g1") }
    let!(:second) { create(:event, :draft, space: space, google_event_id: "g2") }

    around { |example| travel_to(Time.zone.local(2027, 4, 1, 18, 0)) { example.run } }

    it "deletes the drafts and queues one removal for each" do
      delete delete_drafts_admin_events_path, params: range
      expect(flash[:notice]).to start_with("2 draft event(s) deleted.")
      expect(Event.where(id: [first.id, second.id])).to be_empty
      expect(GoogleCalendar::EventDeleteJob)
        .to have_been_enqueued.with("g1", removal_calendar, first.id).exactly(:once)
      expect(GoogleCalendar::EventDeleteJob)
        .to have_been_enqueued.with("g2", removal_calendar, second.id).exactly(:once)
      expect(jobs_of(GoogleCalendar::EventDeleteJob).size).to eq(2)
    end

    context "when a row elsewhere still refers to the last draft",
      mutant_expression: %w[
      Admin::EventsController#delete_drafts
      Admin::EventsController#delete_with_scope
      Admin::EventsController#remove_event
    ] do
      before do
        connection = ActiveRecord::Base.connection
        connection.execute("CREATE TABLE draft_blockers (event_id bigint NOT NULL REFERENCES events (id))")
        connection.execute("INSERT INTO draft_blockers (event_id) VALUES (#{second.id})")
      end

      it "deletes none of the drafts, queues no removal and says so" do
        delete delete_drafts_admin_events_path, params: range
        expect(flash[:alert]).to eq(I18n.t("errors.admin.events.not_deleted"))
        expect(Event.where(id: [first.id, second.id]).count).to eq(2)
        expect(jobs_of(GoogleCalendar::EventDeleteJob)).to be_empty
        expect(GoogleCalendar::PendingChange.count).to eq(0)
      end

      it "refuses to delete that event on its own and keeps it" do
        delete delete_with_scope_admin_event_path(second)
        expect(flash[:alert]).to eq(I18n.t("errors.admin.events.not_deleted"))
        expect(Event.exists?(second.id)).to be(true)
        expect(jobs_of(GoogleCalendar::EventDeleteJob)).to be_empty
      end
    end
  end
end
