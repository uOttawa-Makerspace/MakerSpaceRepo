# frozen_string_literal: true

require "rails_helper"

# Chunk 11 gap-closer for Admin::EventsController: the non-admin matrix, create
# branches, update scopes (non-recurring / all / this / invalid), delete scopes,
# json shape corners, publish / delete_drafts failure paths and copy.
#
# Fixtures use fixed UTC instants. The controller parses the posted strings with
# `Time.parse(...).utc` (container TZ, UTC in the devcontainer and CI), so the
# strings below are UTC walls.

RSpec.describe "Admin events gaps",
  type: :request,
  mutant_expression: [
    "Admin::EventsController*",
    "Admin::Events::PublicationsController*",
  ] do
  let(:space) { create(:space) }
  let(:admin) { create(:user, :admin, booking_approval: true) }
  # a weekly Monday series starting 2025-05-05 15:00 UTC (1 hour long)
  let(:series_rule) { "DTSTART:20250505T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5" }
  let(:series) do
    create(:event, space: space, title: "Series", created_by: create(:user, :staff),
                   start_time: Time.utc(2025, 5, 5, 15, 0), end_time: Time.utc(2025, 5, 5, 16, 0),
                   recurrence_rule: series_rule)
  end

  def log_in!(user)
    post login_authentication_path,
         params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  def event_attrs(overrides = {})
    { event_type: "meeting", title: "Titled", description: "Desc", space_id: space.id,
      utc_start_time: "2027-04-01T10:00:00Z", utc_end_time: "2027-04-01T11:00:00Z" }.merge(overrides)
  end

  # ---------------------------------------------------------------- role matrix

  describe "non-admin callers (AdminAreaController#ensure_admin)" do
    let!(:event) { create(:event, space: space, title: "Untouched") }
    let!(:draft) { create(:event, :draft, space: space, title: "DraftUntouched") }

    {
      guest: nil,
      regular: :regular_user,
      staff: :staff
    }.each do |role, trait|
      context "as a #{role}" do
        before { log_in!(create(:user, trait, booking_approval: true)) if trait }

        it "bounces create, update, delete_with_scope, publish, unpublish, delete_drafts and copy to / and changes nothing" do
          post admin_events_path, params: { event: event_attrs(title: "Intruder") }
          expect_admin_area_bounce(guest: trait.nil?)

          patch admin_event_path(event), params: { event: event_attrs(title: "Hacked") }
          expect_admin_area_bounce(guest: trait.nil?)

          delete delete_with_scope_admin_event_path(event)
          expect_admin_area_bounce(guest: trait.nil?)

          patch publish_admin_event_path(draft)
          expect_admin_area_bounce(guest: trait.nil?)

          delete admin_event_publication_path(event)
          expect_admin_area_bounce(guest: trait.nil?)

          delete delete_drafts_admin_events_path, params: { space_id: space.id,
                                                            view_start_date: "2000-01-01",
                                                            view_end_date: "2100-01-01" }
          expect_admin_area_bounce(guest: trait.nil?)

          post copy_admin_events_path, params: { space_id: space.id }
          expect_admin_area_bounce(guest: trait.nil?)

          expect(Event.where(title: "Intruder")).to be_empty
          expect(event.reload.title).to eq("Untouched")
          expect(event.draft).to be(false)
          expect(Event.exists?(event.id)).to be(true)
          expect(draft.reload.draft).to be(true)
          expect(Event.exists?(draft.id)).to be(true)
        end

        it "bounces the json feed to /" do
          get json_admin_events_path(id: space.id)
          expect_admin_area_bounce(guest: trait.nil?)
        end
      end
    end
  end

  # ---------------------------------------------------------------- create

  describe "POST create",
    mutant_expression: %w[
      Admin::EventsController#parse_event_times
      Admin::EventsController#create
      Admin::EventsController#dialog_fields
      Admin::EventsController#event_params
      Admin::EventsController#staff_ids
      Admin::EventsController#refusing_invalid
    ] do
    before { log_in!(admin) }

    it "keeps an explicit title" do
      post admin_events_path, params: { event: event_attrs(title: "Maker Meetup") }
      expect(flash[:notice]).to eq("Event created successfully.")
      expect(Event.order(:id).last.title).to eq("Maker Meetup")
    end

    it "flashes the validation failure when the space is missing" do
      expect do
        post admin_events_path, params: { event: event_attrs(space_id: "") }
      end.not_to change(Event, :count)
      expect(flash[:alert]).to eq("Failed to create event: Space must exist")
    end

    it "opens the create failure message in French for a French request" do
      post admin_events_path(locale: "fr"), params: { event: event_attrs(utc_end_time: "2027-04-01T10:00:00Z") }
      expect(flash[:alert]).to start_with("Impossible de créer l'événement :")
    end

    it "flashes the validation failure when the end is not after the start" do
      post admin_events_path, params: { event: event_attrs(utc_end_time: "2027-04-01T10:00:00Z") }
      expect(flash[:alert]).to eq("Failed to create event: Start time must be before the end time")
    end

    it "creates one EventAssignment per staff_select entry" do
      staff_a = create(:user, :staff)
      staff_b = create(:user, :staff)
      post admin_events_path, params: { event: event_attrs, staff_select: [staff_a.id, staff_b.id] }
      created = Event.order(:id).last
      expect(created.event_assignments.pluck(:user_id)).to match_array([staff_a.id, staff_b.id])
    end

    it "saves a training event without a training as a draft (the training rule only applies once published)" do
      post admin_events_path, params: { event: event_attrs(event_type: "training") }
      created = Event.order(:id).last
      expect(flash[:notice]).to eq("Event created successfully.")
      expect(created.event_type).to eq("training")
      expect(created.training_id).to be_nil
      expect(created.draft).to be(true)
    end

    it "does not push a draft to Google Calendar" do
      post admin_events_path, params: { event: event_attrs }
      expect(GoogleCalendar::EventPushJob).not_to have_been_enqueued
    end

    it "redirects with an alert and creates nothing when the utc_* params are missing" do
      expect do
        post admin_events_path, params: { event: event_attrs.except(:utc_start_time, :utc_end_time) }
      end.not_to change(Event, :count)
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Start and end times are required.")
    end

    it "answers an unparsable time in the chosen language" do
      post admin_events_path, params: { locale: "fr", event: event_attrs(utc_end_time: "not a time") }
      expect(flash[:alert]).to eq("Les heures de début et de fin sont requises.")
    end

    it "redirects with an alert and creates nothing when a time cannot be parsed" do
      expect do
        post admin_events_path, params: { event: event_attrs(utc_end_time: "not a time") }
      end.not_to change(Event, :count)
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Start and end times are required.")
    end
  end

  # ---------------------------------------------------------------- update

  describe "PATCH update",
    mutant_expression: %w[
      Admin::EventsController#parse_event_times
      Admin::EventsController#save_edit
      Admin::EventsController#update
      Admin::EventsController#dialog_fields
      Admin::EventsController#event_params
      Admin::EventsController#keep_dialog_times?
      Admin::EventsController#series_rule
      Admin::EventsController#update_this_occurrence
      Admin::EventsController#refusing_invalid
      Admin::EventsController#staff_ids
    ] do
    before { log_in!(admin) }

    it "edits a non-repeating event as a whole when the scope 'this' is posted" do
      event = create(:event, space: space, title: "Plain")
      expect do
        patch admin_event_path(event), params: { update_scope: "this", event: event_attrs(title: "Renamed") }
      end.not_to change(Event, :count)
      expect(flash[:notice]).to eq("Event updated successfully.")
      expect(event.reload).to have_attributes(title: "Renamed", recurrence_rule: nil)
    end

    it "redirects with an alert and keeps the record when the utc_* params are missing" do
      event = create(:event, space: space, title: "Keep")
      patch admin_event_path(event), params: { event: event_attrs(title: "Changed").except(:utc_start_time) }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Start and end times are required.")
      expect(event.reload.title).to eq("Keep")
    end

    it "redirects with an alert and keeps the record when a time cannot be parsed" do
      event = create(:event, space: space, title: "Keep")
      patch admin_event_path(event), params: { event: event_attrs(title: "Changed", utc_start_time: "99:99 tomorrow") }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Start and end times are required.")
      expect(event.reload.title).to eq("Keep")
    end

    it "opens the update failure message in French for a French request" do
      event = create(:event, space: space, title: "Keep")
      patch admin_event_path(event, locale: "fr"), params: { event: event_attrs(utc_end_time: "2027-04-01T09:00:00Z") }
      expect(flash[:alert]).to start_with("Impossible de modifier l'événement :")
    end

    it "flashes the validation failure of a non-recurring update and keeps the record" do
      event = create(:event, space: space, title: "Keep")
      patch admin_event_path(event),
            params: { event: event_attrs(utc_end_time: "2027-04-01T09:00:00Z") }
      expect(flash[:alert]).to eq("Failed to update event: Start time must be before the end time")
      expect(event.reload.title).to eq("Keep")
    end

    it "changes the assignments to the submitted staff_select list" do
      old_staff = create(:user, :staff)
      new_staff = create(:user, :staff)
      event = create(:event, space: space)
      create(:event_assignment, event: event, user: old_staff)

      patch admin_event_path(event),
            params: { event: event_attrs, staff_select: [new_staff.id], shown_staff: ["", old_staff.id] }
      expect(event.reload.event_assignments.pluck(:user_id)).to eq([new_staff.id])

      patch admin_event_path(event), params: { event: event_attrs, shown_staff: ["", new_staff.id] }
      expect(event.reload.event_assignments).to be_empty
    end

    it "falls back to the capitalized event_type when the title is blanked" do
      event = create(:event, space: space, title: "Named")
      patch admin_event_path(event), params: { event: event_attrs(title: "  ") }
      expect(event.reload.title).to eq("Meeting")
    end

    it "answers 404 for an unknown event" do
      patch admin_event_path(id: 99_999_999), params: { event: event_attrs }
      expect(response).to have_http_status(:not_found)
    end

    it "pushes a published event to Google Calendar after updating" do
      event = create(:event, space: space)
      patch admin_event_path(event), params: { event: event_attrs }
      expect(GoogleCalendar::EventPushJob).to have_been_enqueued.with(event.id).exactly(:once)
    end

    context "recurring event, scope 'all'" do
      # The time of day of the rewritten DTSTART comes from the DTSTART line of
      # the POSTED rule (the calendar UI sends it in sync with utc_start_time).
      it "moves the whole series to the new time of day, keeps the series date and the rule, and flashes that the event was updated" do
        # the scope also leaves created_by_id and space_id alone.
        patch admin_event_path(series),
              params: { update_scope: "all",
                        event: event_attrs(utc_start_time: "2027-04-01T16:30:00Z",
                                           utc_end_time: "2027-04-01T17:45:00Z",
                                           recurrence_rule: "DTSTART:20270401T163000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5",
                                           title: "Series v2") }

        expect(flash[:notice]).to eq("Event updated successfully.")
        series.reload
        expect(series.title).to eq("Series v2")
        expect(series.start_time).to eq(Time.utc(2025, 5, 5, 16, 30))
        expect(series.end_time).to eq(Time.utc(2025, 5, 5, 17, 45))
        expect(series.recurrence_rule).to eq("DTSTART;TZID=America/Toronto:20250505T123000\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5")
        expect(series.created_by.role).to eq("staff")
        expect(series.updated_by_id).to eq(admin.id)
        expect(series.space_id).to eq(space.id)
      end

      it "keeps a deleted day deleted when the series moves to another time" do
        delete delete_with_scope_admin_event_path(series),
               params: { scope: "single", start_date: "2025-05-12T15:00:00Z" }
        later = event_attrs(utc_start_time: "2025-05-05T16:00:00Z", utc_end_time: "2025-05-05T17:00:00Z",
                            recurrence_rule: "DTSTART:20250505T160000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5")
        patch admin_event_path(series), params: { update_scope: "all", event: later }

        window = Time.utc(2025, 5, 1)..Time.utc(2025, 7, 1)
        occurrences = RecurringSeries.for_record(series.reload).occurrences_starting_in(window, limit: 10).occurrences
        starts = occurrences.map(&:starts_at)
        expect(starts.map { |time| time.strftime("%-m/%-d %H:%M") })
          .to eq(["5/5 12:00", "5/19 12:00", "5/26 12:00", "6/2 12:00"])
      end

      it "keeps the excluded day of a series cut the old way" do
        start = "DTSTART;TZID=America/Toronto:20250505T110000"
        old_cut = "RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20250525T150000Z"
        series.update!(recurrence_rule: "#{start}\n#{old_cut}\nEXDATE:20250512T150000Z")
        posted = "#{start}\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20250526T035959Z"
        kept = { update_scope: "all", keep_series_times: "1", event: event_attrs(recurrence_rule: posted) }
        patch admin_event_path(series), params: kept

        expect(series.reload.recurrence_rule).to eq("#{posted}\nEXDATE:20250512T150000Z")
      end

      it "stores the submitted rule verbatim when the frequency changed" do
        new_rule = "DTSTART:20270401T160000Z\nRRULE:FREQ=WEEKLY;BYDAY=TH;COUNT=3"
        patch admin_event_path(series),
              params: { update_scope: "all",
                        event: event_attrs(recurrence_rule: new_rule) }
        expect(series.reload.recurrence_rule).to eq(new_rule)
      end
    end

    context "recurring event, scope 'this'" do
      it "excludes the occurrence from the series and creates a standalone replacement event" do
        series # create the master first
        expect do
          patch admin_event_path(series),
                params: { update_scope: "this",
                          event: event_attrs(utc_start_time: "2025-05-12T17:00:00Z",
                                             utc_end_time: "2025-05-12T18:00:00Z",
                                             title: "Moved occurrence") }
        end.to change(Event, :count).by(1)

        expect(flash[:notice]).to eq("This event occurrence updated successfully.")
        expect(series.reload.recurrence_rule).to eq("#{series_rule}\nEXDATE:20250512T150000Z")
        replacement = Event.order(:id).last
        expect(replacement.title).to eq("Moved occurrence")
        expect(replacement.recurrence_rule).to be_nil
        expect(replacement.start_time).to eq(Time.utc(2025, 5, 12, 17, 0))
        expect(replacement.end_time).to eq(Time.utc(2025, 5, 12, 18, 0))
        expect(replacement.created_by_id).to eq(admin.id)
        expect(replacement.updated_by_id).to be_nil
        expect(series.created_by_id).not_to eq(admin.id)
        expect(series.updated_by_id).to eq(admin.id)
      end

      it "assigns the submitted staff to the replacement event only" do
        staff = create(:user, :staff)
        patch admin_event_path(series),
              params: { update_scope: "this", staff_select: [staff.id],
                        event: event_attrs(utc_start_time: "2025-05-12T17:00:00Z",
                                           utc_end_time: "2025-05-12T18:00:00Z") }
        expect(Event.order(:id).last.event_assignments.pluck(:user_id)).to eq([staff.id])
        expect(series.reload.event_assignments).to be_empty
      end

      it "answers 422 and leaves the series unchanged when the replacement is invalid" do
        patch admin_event_path(series),
              params: { update_scope: "this",
                        event: event_attrs(utc_start_time: "2025-05-12T18:00:00Z",
                                           utc_end_time: "2025-05-12T17:00:00Z") }
        expect(response).to have_http_status(:unprocessable_content)
        expect(series.reload.recurrence_rule).to eq(series_rule)
        expect(Event.count).to eq(1)
      end

      it "queues no Google job when the replacement is invalid" do
        series
        patch admin_event_path(series),
              params: { update_scope: "this",
                        event: event_attrs(utc_start_time: "2025-05-12T18:00:00Z",
                                           utc_end_time: "2025-05-12T17:00:00Z") }
        expect(GoogleCalendar::EventPushJob).not_to have_been_enqueued
        expect(GoogleCalendar::EventDeleteJob).not_to have_been_enqueued
      end
    end

    it "flashes an error for an unknown update scope on a recurring event" do
      patch admin_event_path(series), params: { update_scope: "bogus", event: event_attrs }
      expect(flash[:alert]).to eq("Invalid update scope.")
      expect(series.reload.title).to eq("Series")
    end
  end

  # ---------------------------------------------------------------- delete scopes

  describe "DELETE delete_with_scope on a recurring event",
    mutant_expression: %w[
      Admin::EventsController#shorten_event_series
      Admin::EventsController#delete_with_scope
      Admin::EventsController#remove_event
    ] do
    before { log_in!(admin) }

    it "single: appends an EXDATE for the chosen occurrence and keeps the series" do
      delete delete_with_scope_admin_event_path(series),
             params: { scope: "single", start_date: "2025-05-12T15:00:00Z" }
      expect(flash[:notice]).to eq("This occurrence deleted.")
      expect(Event.exists?(series.id)).to be(true)
      expect(series.reload.updated_by_id).to eq(admin.id)
      expect(series.reload.recurrence_rule).to eq(
        "DTSTART;TZID=America/Toronto:20250505T110000\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5\nEXDATE:20250512T150000Z"
      )
    end

    it "following: ends the series with the day before the chosen occurrence, and takes the place of its count" do
      delete delete_with_scope_admin_event_path(series),
             params: { scope: "following", start_date: "2025-05-19T15:00:00Z" }
      expect(flash[:notice]).to eq("This and following deleted.")
      expect(series.reload.updated_by_id).to eq(admin.id)
      expect(series.reload.recurrence_rule).to eq(
        "DTSTART;TZID=America/Toronto:20250505T110000\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20250519T035959Z"
      )
    end

    it "following: a page still showing the series before an earlier cut does not bring occurrences back" do
      following = lambda do |start|
        delete delete_with_scope_admin_event_path(series), params: { scope: "following", start_date: start }
      end
      following.call("2025-05-19T15:00:00Z")
      cut = series.reload.recurrence_rule

      following.call("2025-06-02T15:00:00Z")

      expect(flash[:notice]).to eq("This and following deleted.")
      expect(series.reload.recurrence_rule).to eq(cut)
    end

    it "single: an unparsable start_date is answered like a missing one and keeps the series" do
      delete delete_with_scope_admin_event_path(series), params: { scope: "single", start_date: "not a date" }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Start date is required.")
      expect(series.reload.recurrence_rule).to eq(series_rule)
    end

    it "following: an unparsable start_date is answered like a missing one and keeps the series" do
      delete delete_with_scope_admin_event_path(series), params: { scope: "following", start_date: "not a date" }
      expect(flash[:alert]).to eq("Start date is required.")
      expect(series.reload.recurrence_rule).to eq(series_rule)
    end

    it "following: needs a start_date" do
      delete delete_with_scope_admin_event_path(series), params: { scope: "following" }
      expect(flash[:alert]).to eq("Start date is required.")
      expect(series.reload.recurrence_rule).to eq(series_rule)
    end
  end

  # ---------------------------------------------------------------- json corners

  describe "GET json corners", mutant_expression: "Admin::EventsController#json" do
    before { log_in!(admin) }

    def entries_for(space_id)
      get json_admin_events_path(id: space_id), params: { start: 1.week.ago.iso8601, end: 1.week.from_now.iso8601 }
      response.parsed_body.flat_map { |group| group["events"] }
    end

    it "answers 400 when the space id is blank" do
      get json_admin_events_path(id: " ")
      expect(response).to have_http_status(:bad_request)
      expect(response.parsed_body).to eq("error" => "Space ID is required")
    end

    it "renders the grey gradient and an Unassigned user for an event without staff" do
      create(:event, space: space, title: "Solo")
      entry = entries_for(space.id).first
      expect(entry["extendedProps"]["assignedUsers"]).to eq([{ "id" => 0, "name" => "Unassigned" }])
      expect(entry["extendedProps"]["background"])
        .to eq("linear-gradient(to right, #bbb 0.0%, #bbb 100.0%);")
    end

    it "marks drafts with opacity in the gradient" do
      create(:event, :draft, space: space)
      expect(entries_for(space.id).first["extendedProps"]["background"])
        .to eq("linear-gradient(to right, #bbb 0.0%, #bbb 100.0%); opacity: 0.8;")
    end

    it "splits the gradient evenly across assigned staff using their StaffSpace colours" do
      staff_a = create(:user, :staff)
      staff_b = create(:user, :staff)
      colors = {}
      [staff_a, staff_b].each { |u| colors[u.id] = StaffSpace.create!(user: u, space: space, color: "#000000").color }
      event = create(:event, space: space, title: "Duo")
      [staff_a, staff_b].each { |u| create(:event_assignment, event: event, user: u) }

      entry = entries_for(space.id).first
      a, b = colors.values_at(staff_a.id, staff_b.id)
      expect(entry["extendedProps"]["background"])
        .to eq("linear-gradient(to right, #{a} 0.0%, #{a} 50.0%, #{b} 50.0%, #{b} 100.0%);")
      expect(entry["extendedProps"]["assignedUsers"])
        .to eq([{ "id" => staff_a.id, "name" => staff_a.name }, { "id" => staff_b.id, "name" => staff_b.name }])
    end

    it "builds a staffed training title from the training, course and language" do
      staff = create(:user, :staff, name: "Alex Trainer")
      training = create(:training, name_en: "Laser 101")
      event = create(:event, :training, space: space, title: "Training", training: training,
                                        language: "EN")
      create(:event_assignment, event: event, user: staff)
      expect(entries_for(space.id).first["title"])
        .to eq("Laser 101 (#{event.course_name.name} - EN) for Alex Trainer")
    end
  end

  # ---------------------------------------------------------------- publish / drafts

  describe "publish and delete_drafts failure paths",
    mutant_expression: [
      "Admin::EventsController#publish",
      "Admin::EventsController#publish_one",
      "Admin::EventsController#delete_drafts",
      "Admin::EventsController#parse_view_range",
      "Admin::EventsController#parse_view_time",
      "Admin::EventsController#view_range_action?",
    ] do
    before { log_in!(admin) }

    it "flashes the failure when a single publish cannot save" do
      event = create(:event, :draft, space: space, event_type: "training")
      patch publish_admin_event_path(event)
      expect(flash[:alert]).to eq("Failed to publish event: Training This field is required.")
      expect(event.reload.draft).to be(true)
    end

    it "opens the publish failure message in French for a French request" do
      event = create(:event, :draft, space: space, event_type: "training")
      patch publish_admin_event_path(event, locale: "fr")
      expect(flash[:alert]).to start_with("Impossible de publier l'événement :")
    end

    it "alerts for a batch publish without view dates and publishes nothing" do
      draft = create(:event, :draft, space: space)
      patch publish_admin_events_path, params: { space_id: space.id }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Start and end dates are required.")
      expect(draft.reload.draft).to be(true)
    end

    it "alerts for a batch publish with an unparsable view date and publishes nothing" do
      draft = create(:event, :draft, space: space)
      patch publish_admin_events_path, params: { space_id: space.id, view_start_date: "x", view_end_date: "2027-04-02" }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Start and end dates are required.")
      expect(draft.reload.draft).to be(true)
    end

    it "alerts for delete_drafts with an unparsable view date and deletes nothing" do
      draft = create(:event, :draft, space: space)
      delete delete_drafts_admin_events_path,
             params: { space_id: space.id, view_start_date: "2027-04-01", view_end_date: "garbage" }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Start and end dates are required.")
      expect(Event.exists?(draft.id)).to be(true)
    end

    it "alerts for delete_drafts without view dates and deletes nothing" do
      draft = create(:event, :draft, space: space)
      delete delete_drafts_admin_events_path, params: { space_id: space.id }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Start and end dates are required.")
      expect(Event.exists?(draft.id)).to be(true)
    end

    it "delete_drafts alerts on a missing space id" do
      draft = create(:event, :draft, space: space)
      delete delete_drafts_admin_events_path,
             params: { view_start_date: "2000-01-01", view_end_date: "2100-01-01" }
      expect(flash[:alert]).to eq("Space ID is required.")
      expect(Event.exists?(draft.id)).to be(true)
    end
  end

  # ---------------------------------------------------------------- copy

  describe "POST copy",
    mutant_expression: %w[
      Admin::EventsController#copy
      Admin::EventsController#copy_dates
      Admin::EventsController#parse_copy_date
      Admin::EventsController#copy_published_events
      Admin::EventsController#copy_event_as_draft
    ] do
    before { log_in!(admin) }

    it "copies published non-recurring events (and their assignments) as drafts, skipping drafts and recurring ones" do
      staff = create(:user, :staff)
      source = create(:event, space: space, title: "Source", description: "Orig",
                              start_time: Time.utc(2027, 4, 5, 14, 0), end_time: Time.utc(2027, 4, 5, 15, 30))
      source.update!(updated_by: staff)
      create(:event_assignment, event: source, user: staff)
      create(:event, :draft, space: space, title: "SkippedDraft",
                             start_time: Time.utc(2027, 4, 6, 14, 0), end_time: Time.utc(2027, 4, 6, 15, 0))
      create(:event, :recurring, space: space, title: "SkippedRecurring",
                                 start_time: Time.utc(2027, 4, 7, 14, 0), end_time: Time.utc(2027, 4, 7, 15, 0))
      outside = create(:event, space: space, title: "Outside",
                               start_time: Time.utc(2027, 4, 20, 14, 0), end_time: Time.utc(2027, 4, 20, 15, 0))

      expect do
        post copy_admin_events_path,
             params: { space_id: space.id, source_range: "2027-04-05 to 2027-04-11", target_date: "2027-05-03" }
      end.to change(Event, :count).by(1)

      expect(flash[:notice])
        .to eq("1 published event(s) copied to 2027-05-03. Recurring events were skipped.")
      copy = Event.where(title: "Source").where.not(id: source.id).first
      expect(copy.draft).to be(true)
      expect(copy.description).to eq("Orig")
      expect(copy.google_event_id).to be_nil
      expect(copy.updated_by_id).to be_nil
      expect(copy.event_assignments.pluck(:user_id)).to eq([staff.id])
      # target date (Eastern midnight) + the original offset into the Eastern day:
      # 14:00 UTC on Apr 5 is 10:00 EDT, so the copy is 10:00 EDT on May 3
      expect(copy.start_time).to eq(Time.utc(2027, 5, 3, 14, 0))
      expect(copy.end_time).to eq(Time.utc(2027, 5, 3, 15, 30))
      expect(Event.where(title: %w[SkippedDraft SkippedRecurring Outside]).count).to eq(3)
      expect(outside.reload.start_time).to eq(Time.utc(2027, 4, 20, 14, 0))
    end

    # The app's zone is Eastern; clocks went forward on 2027-03-14 at 02:00. A copy keeps its wall clock time
    # whether the source day or the target day is the day of the change.
    it "keeps the wall clock time when copying from the day clocks go forward to a normal day" do
      source = create(:event, space: space, title: "DstSource",
                              start_time: Time.utc(2027, 3, 14, 14, 0), end_time: Time.utc(2027, 3, 14, 15, 0))
      post copy_admin_events_path,
           params: { space_id: space.id, source_range: "2027-03-14 to 2027-03-14", target_date: "2027-03-21" }
      copy = Event.where(title: "DstSource").where.not(id: source.id).first
      expect(copy.start_time).to eq(Time.utc(2027, 3, 21, 14, 0)) # 10:00 EDT
      expect(copy.end_time).to eq(Time.utc(2027, 3, 21, 15, 0))
    end

    it "keeps the wall clock time when copying onto the day clocks go forward" do
      source = create(:event, space: space, title: "DstTarget",
                              start_time: Time.utc(2027, 3, 7, 15, 0), end_time: Time.utc(2027, 3, 7, 16, 0))
      post copy_admin_events_path,
           params: { space_id: space.id, source_range: "2027-03-07 to 2027-03-07", target_date: "2027-03-14" }
      copy = Event.where(title: "DstTarget").where.not(id: source.id).first
      expect(copy.start_time).to eq(Time.utc(2027, 3, 14, 14, 0)) # 10:00 EDT (source was 10:00 EST)
    end

    it "copies nothing when one of the events cannot be saved" do
      create(:event, space: space, title: "First",
                     start_time: Time.utc(2027, 4, 5, 14, 0), end_time: Time.utc(2027, 4, 5, 15, 0))
      create(:event, space: space, title: "Second",
                     start_time: Time.utc(2027, 4, 6, 14, 0), end_time: Time.utc(2027, 4, 6, 15, 0))
      calls = 0
      allow_any_instance_of(Event).to receive(:save!).and_wrap_original do |original, *args|
        calls += 1
        raise ActiveRecord::RecordInvalid, original.receiver if calls == 2

        original.call(*args)
      end
      expect do
        post copy_admin_events_path,
             params: { space_id: space.id, source_range: "2027-04-05 to 2027-04-11", target_date: "2027-05-03" }
      end.not_to change(Event, :count)
      expect(flash[:alert]).to start_with("No events were copied.")
    end

    # One example for each: the alert of an earlier request is still readable after a later one.
    { "a range that names no date" => ["garbage to nonsense", "2027-05-03"],
      "a range of three dates" => ["2027-04-05 to 2027-04-06 to 2027-04-07", "2027-05-03"],
      "a target that is no date" => ["2027-04-05 to 2027-04-11", "2027-13-45"] }.each do |what, (range, target)|
      it "copies nothing and asks for valid dates for #{what}" do
        create(:event, space: space, start_time: Time.utc(2027, 4, 5, 14), end_time: Time.utc(2027, 4, 5, 15))
        fields = { space_id: space.id, source_range: range, target_date: target }

        expect { post copy_admin_events_path, params: fields }.not_to change(Event, :count)
        expect(flash[:alert]).to start_with("The events were not copied. Choose the dates")
      end
    end

    it "asks for valid dates in French on a French page" do
      post copy_admin_events_path,
           params: { space_id: space.id, source_range: "rien", target_date: "2027-05-03", locale: "fr" }
      expect(flash[:alert]).to start_with("Les événements n'ont pas été copiés.")
    end

    # What the date picker writes: one date for one day, and its page's own word between two dates.
    { "one day" => ["2027-04-05", ["First day"]],
      "a range written on a French page" => ["2027-04-05 au 2027-04-11", ["First day", "Second day"]] }
        .each do |what, (range, titles)|
      it "copies #{what}" do
        create(:event, space: space, title: "First day",
          start_time: Time.utc(2027, 4, 5, 14), end_time: Time.utc(2027, 4, 5, 15))
        create(:event, space: space, title: "Second day",
          start_time: Time.utc(2027, 4, 6, 14), end_time: Time.utc(2027, 4, 6, 15))

        fields = { space_id: space.id, source_range: range, target_date: "2027-05-03" }

        expect { post copy_admin_events_path, params: fields }.to change(Event, :count).by(titles.size)
        expect(Event.where(draft: true).order(:start_time).pluck(:title)).to eq(titles)
      end
    end
  end
end
