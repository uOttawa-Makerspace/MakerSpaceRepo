# frozen_string_literal: true

require "rails_helper"

# Minimal HTTP contract spec for Admin::EventsController (admin-area).
# Focus: request routing, the UNREACHABLE "Space ID is required" guard on
# json (route requires :id — pinned with id: 0 instead), publish /
# delete flows under admin auth. Non-admin POST/PATCH/DELETE
# activities are redirects to / by AdminAreaController#ensure_admin.

RSpec.describe "Admin events contract", type: :request, mutant_expression: "Admin::EventsController*" do
  let(:space) { create(:space) }
  let(:admin) { create(:user, :admin, booking_approval: true) }

  def log_in!(user)
    post login_authentication_path,
         params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
    follow_redirect!
  end

  # NOTE: the controller's `params[:id].blank? → 400` guard on `json` is
  # UNREACHABLE through the real routes: the line is `get 'json/:id'`, so
  # :id is a required segment and omitting it fails at path-helper level.
  # Pinned with an unknown space id (0) instead → 200 + empty payload.
  it "admin json for an unknown space id → 200 with an empty payload" do
    log_in!(admin)
    get json_admin_events_path(id: 0), params: { start: "2027-04-01", end: "2027-04-02" }
    expect(response.status).to eq(200)
    expect(response.parsed_body).to eq([])
  end

  it "json groups events under event_type with ids event-<id>" do
    event = create(:event, space: space, title: "Board", event_type: "meeting",
                           created_by: admin,
                           start_time: Time.utc(2027, 4, 1, 14, 0),
                           end_time: Time.utc(2027, 4, 1, 15, 0))
    log_in!(admin)
    get json_admin_events_path(id: space.id), params: { start: "2027-04-01", end: "2027-04-02" }
    expect(response.status).to eq(200)

    body = response.parsed_body
    expect(body).to contain_exactly(
      "id" => "meeting",
      "events" => contain_exactly(
        "id" => "event-#{event.id}",
        "title" => "Board",
        "start" => "2027-04-01T10:00:00-04:00",
        "end" => "2027-04-01T11:00:00-04:00",
        "allDay" => false,
        "extendedProps" => hash_including(
          "draft" => false,
          "eventType" => "meeting",
          "name" => "Meeting"
        )
      )
    )
  end

  it "json drafts surface their draft state, their repeat and the (Draft) title marker" do
    create(:event, :draft, :recurring, space: space, title: "Draft",
                                       created_by: admin)
    log_in!(admin)
    get json_admin_events_path(id: space.id), params: { start: 1.day.ago.iso8601, end: 6.weeks.from_now.iso8601 }
    entry = response.parsed_body.first["events"].first
    expect(entry["title"]).to eq("✎ Draft")
    expect(entry["extendedProps"]["draft"]).to be(true)
    expect(entry["extendedProps"]["series"]).to eq("frequency" => "WEEKLY", "weekdays" => ["MO"], "until" => nil)
    expect(entry["allDay"]).to be(false)
  end

  describe "json for the range the calendar shows (?start&end)", mutant_expression: "Admin::EventsController#json" do
    let(:zone) { RecurrenceRule::ZONE }

    def event!(title, starts, ends, rule = nil)
      create(:event, space: space, title: title, created_by: admin, start_time: starts, end_time: ends, recurrence_rule: rule)
    end

    def titles
      response.parsed_body.flat_map { |group| group["events"] }.map { |row| row["title"] }
    end

    before do
      event!("Inside", zone.local(2027, 3, 16, 9), zone.local(2027, 3, 16, 10))
      event!("Overnight", zone.local(2027, 3, 13, 22), zone.local(2027, 3, 14, 2))
      event!("Last week", zone.local(2027, 3, 9, 9), zone.local(2027, 3, 9, 10))
      event!("Next week", zone.local(2027, 3, 21, 9), zone.local(2027, 3, 21, 10))
      event!("Weekly", zone.local(2027, 1, 4, 9), zone.local(2027, 1, 4, 10), "RRULE:FREQ=WEEKLY;BYDAY=MO")
      event!("Later weekly", zone.local(2027, 4, 5, 9), zone.local(2027, 4, 5, 10), "RRULE:FREQ=WEEKLY;BYDAY=MO")
      log_in!(admin)
    end

    it "sends the one-off events and the occurrences of the series that overlap the range" do
      get json_admin_events_path(id: space.id), params: { start: "2027-03-14T00:00:00", end: "2027-03-21T00:00:00" }

      expect(response.status).to eq(200)
      expect(titles).to contain_exactly("Inside", "Overnight", "Weekly")
      weekly = response.parsed_body.flat_map { |group| group["events"] }.find { |row| row["title"] == "Weekly" }
      expect(weekly.values_at("start", "end")).to eq(%w[2027-03-15T09:00:00-04:00 2027-03-15T10:00:00-04:00])
    end

    it "refuses a request without a range, as the other feeds do" do
      get json_admin_events_path(id: space.id)

      expect(response.status).to eq(400)
      expect(response.parsed_body).to eq("error" => I18n.t("errors.calendar.window_invalid"))
    end

    it "answers 400 with the reason for a range it cannot read or one over 100 days" do
      get json_admin_events_path(id: space.id), params: { start: "2027-03-14T00:00:00", end: "soon" }
      expect(response.status).to eq(400)
      expect(response.parsed_body).to eq("error" => I18n.t("errors.calendar.window_invalid"))

      get json_admin_events_path(id: space.id), params: { start: "2027-01-01", end: "2027-06-01" }
      expect(response.status).to eq(400)
      expect(response.parsed_body).to eq("error" => "The calendar can show at most 100 days at a time.")
    end
  end

  it "single publish PATCH marks draft published" do
    event = create(:event, :draft, space: space)
    log_in!(admin)
    patch publish_admin_event_path(event)
    expect(response).to redirect_to(admin_calendar_index_path)
    expect(flash[:notice]).to eq("Event published successfully.")
    expect(event.reload.draft).to be(false)
  end

  it "single publish of a legacy draft with an invalid rule reports the failure" do
    event = create(:event, :draft, space: space)
    event.update_column(:recurrence_rule, "DTSTART:20270301T150000Z\nRRULE:FREQ=MINUTELY")
    log_in!(admin)
    patch publish_admin_event_path(event)
    expect(flash[:notice]).to be_nil
    expect(flash[:alert]).to start_with("Failed to publish event:")
    expect(flash[:alert]).to include("repeating more often than daily")
    expect(event.reload.draft).to be(true)
  end

  it "saves an unrelated edit of a legacy draft with an invalid rule" do
    event = create(:event, :draft, space: space)
    event.update_column(:recurrence_rule, "DTSTART:20270301T150000Z\nRRULE:FREQ=MINUTELY")
    event.reload
    expect(event.update(title: "Renamed")).to be(true)
    expect(event.reload.title).to eq("Renamed")
    expect(event.update(draft: false)).to be(false)
    expect(event.reload.draft).to be(true)
  end

  it "batch publish reports a legacy draft with an invalid rule instead of ignoring it" do
    travel_to(Time.zone.local(2027, 4, 1, 18, 0)) do
      good = create(:event, :draft, space: space)
      bad = create(:event, :draft, space: space, title: "Legacy minutely")
      bad.update_column(:recurrence_rule, "DTSTART:20270301T150000Z\nRRULE:FREQ=MINUTELY")
      log_in!(admin)
      patch publish_admin_events_path, params: {
        space_id: space.id, view_start_date: "2027-03-31", view_end_date: "2027-04-02"
      }
      expect(flash[:notice]).to be_nil
      expect(flash[:alert]).to include("1 event(s) could not be published", "Legacy minutely", "repeating more often than daily")
      expect(good.reload.draft).to be(true)
      expect(bad.reload.draft).to be(true)
    end
  end

  # The view range is built from literal dates and the clock is pinned to the
  # Eastern evening (18:00 EDT = 22:00 UTC on 2027-04-01), the slot where the
  # factory's `Time.zone.now` and the controller's UTC `Time.parse` of the
  # range used to disagree about which calendar day the draft is on.
  it "batch publish over a view range + scoped count + space guard" do
    travel_to(Time.zone.local(2027, 4, 1, 18, 0)) do
      drafts = 2.times.map { create(:event, :draft, space: space) }
      create(:event, space: space) # published earlier, not counted

      log_in!(admin)

      # the view dates are required before the space is checked
      patch publish_admin_events_path, params: {
        view_start_date: "2027-03-31", view_end_date: "2027-04-02"
      }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:alert]).to eq("Space ID is required.")

      patch publish_admin_events_path, params: {
        space_id: space.id,
        view_start_date: "2027-03-31", view_end_date: "2027-04-02"
      }
      expect(flash[:notice]).to eq("2 event(s) published.")
      expect(drafts.map { |e| e.reload.draft }).to all(be(false))
    end
  end

  it "reads a view range without an offset as Eastern time" do
    eastern = ActiveSupport::TimeZone["America/Toronto"]
    before_start = create(:event, :draft, space: space, start_time: eastern.local(2027, 3, 13, 22), end_time: eastern.local(2027, 3, 13, 23))
    at_start = create(:event, :draft, space: space, start_time: eastern.local(2027, 3, 14, 1), end_time: eastern.local(2027, 3, 14, 2))
    at_end = create(:event, :draft, space: space, start_time: eastern.local(2027, 3, 20, 22), end_time: eastern.local(2027, 3, 20, 23))
    after_end = create(:event, :draft, space: space, start_time: eastern.local(2027, 3, 21, 1), end_time: eastern.local(2027, 3, 21, 2))

    log_in!(admin)
    delete delete_drafts_admin_events_path, params: {
      space_id: space.id, view_start_date: "2027-03-14T00:00:00", view_end_date: "2027-03-21T00:00:00"
    }

    expect(Event.where(id: [before_start, at_start, at_end, after_end]).order(:start_time)).to eq([before_start, after_end])
  end

  describe "at the edges of the shown week" do
    let(:zone) { ActiveSupport::TimeZone["America/Toronto"] }
    let(:week) { { space_id: space.id, view_start_date: "2027-03-14T00:00:00", view_end_date: "2027-03-21T00:00:00" } }

    def draft(starts_at, ends_at, *traits)
      create(:event, :draft, *traits, space: space, start_time: starts_at, end_time: ends_at)
    end

    # What the page shows as its own: a draft that starts in [start, end). A draft of the next day (an all-day one
    # starts exactly at the end) is not on the screen, and one that began before the week and reaches into it is
    # shown but left alone.
    let!(:reaching_in) { draft(zone.local(2027, 3, 13, 23), zone.local(2027, 3, 14, 2)) }
    let!(:first_moment) { draft(zone.local(2027, 3, 14), zone.local(2027, 3, 15)) }
    let!(:last_moment) { draft(zone.local(2027, 3, 20, 23, 59, 59), zone.local(2027, 3, 21, 1)) }
    let!(:next_all_day) { draft(zone.local(2027, 3, 21), zone.local(2027, 3, 22)) }

    before { log_in!(admin) }

    it "deletes only the drafts that start in the week" do
      delete delete_drafts_admin_events_path, params: week

      expect(Event.where(space: space).order(:start_time)).to eq([reaching_in, next_all_day])
    end

    it "publishes only the drafts that start in the week" do
      patch publish_admin_events_path, params: week

      expect(Event.where(space: space, draft: true).order(:start_time)).to eq([reaching_in, next_all_day])
    end
  end

  it "reads a view range with an offset as that instant" do
    eastern = ActiveSupport::TimeZone["America/Toronto"]
    inside = create(:event, :draft, space: space, start_time: eastern.local(2027, 3, 14, 1), end_time: eastern.local(2027, 3, 14, 2))
    outside = create(:event, :draft, space: space, start_time: eastern.local(2027, 3, 13, 22), end_time: eastern.local(2027, 3, 13, 23))

    log_in!(admin)
    delete delete_drafts_admin_events_path, params: {
      space_id: space.id, view_start_date: "2027-03-14T00:00:00-05:00", view_end_date: "2027-03-21T00:00:00-04:00"
    }

    expect(Event.exists?(inside.id)).to be(false)
    expect(Event.exists?(outside.id)).to be(true)
  end

  # M61: the batch publish is scoped to the admin's space.
  it "batch publish leaves drafts of another space as drafts and does not push them" do
    travel_to(Time.zone.local(2027, 4, 1, 18, 0)) do
      other_space = create(:space)
      mine = create(:event, :draft, space: space)
      foreign = create(:event, :draft, space: other_space)

      log_in!(admin)
      patch publish_admin_events_path, params: {
        space_id: space.id,
        view_start_date: "2027-03-31", view_end_date: "2027-04-02"
      }
      expect(flash[:notice]).to eq("1 event(s) published.")
      expect(mine.reload.draft).to be(false)
      expect(foreign.reload.draft).to be(true)
      expect(GoogleCalendar::EventPushJob).to have_been_enqueued.with(mine.id).exactly(:once)
      expect(GoogleCalendar::EventPushJob).not_to have_been_enqueued.with(foreign.id)
    end
  end

  it "delete_drafts only removes non-recurring drafts" do
    travel_to(Time.zone.local(2027, 4, 1, 18, 0)) do
      draft = create(:event, :draft, space: space)
      recurring_draft = create(:event, :draft, :recurring, space: space,
                                                           title: "DraftRec")
      published = create(:event, space: space)

      log_in!(admin)
      delete delete_drafts_admin_events_path, params: {
        space_id: space.id,
        view_start_date: "2027-03-31", view_end_date: "2027-04-02"
      }
      expect(flash[:notice])
        .to eq("1 draft event(s) deleted. Any recurring events were untouched and must be deleted separately.")
      expect(Event.find_by(id: draft.id)).to be_nil
      expect(Event.exists?(recurring_draft.id)).to be(true)
      expect(Event.exists?(published.id)).to be(true)
    end
  end

  it "create POST: blank titles fall back to the capitalized event_type" do
    log_in!(admin)
    # space_id is required at the model level; without it the flash never
    # gets its notice (record fails validation on purpose) — so pin with it
    post admin_events_path, params: {
      event: { event_type: "meeting", description: "In-person",
               space_id: space.id,
               utc_start_time: "2027-04-01 10:00",
               utc_end_time: "2027-04-01 11:00" }
    }
    expect(flash[:notice]).to eq("Event created successfully.")
    created = Event.order(:id).last
    expect(created.title).to eq("Meeting")
    expect(created.draft).to be(true) # kept as a draft on this path
    expect(created.event_type).to eq("meeting")
    expect(created.created_by_id).to eq(admin.id)
    expect(created.space_id).to eq(space.id)
    expect(created.description).to eq("In-person")
    expect(created.start_time).to eq(Time.utc(2027, 4, 1, 10, 0))
    expect(created.end_time).to eq(Time.utc(2027, 4, 1, 11, 0))
  end

  it "update PATCH (non-recurring) with a title" do
    creator = create(:user, :staff)
    event = create(:event, space: space, title: "Update-me", created_by: creator)
    log_in!(admin)
    # space_id must ride along: leaving it blank fails validation and the
    # notice flash is never set
    patch admin_event_path(event), params: {
      event: { event_type: "meeting", title: "Updated title",
               description: "New description",
               space_id: space.id,
               utc_start_time: "2027-04-01 10:00",
               utc_end_time: "2027-04-01 11:00" }
    }
    expect(flash[:notice]).to eq("Event updated successfully.")
    event.reload
    expect(event.title).to eq("Updated title")
    expect(event.description).to eq("New description")
    expect(event.start_time).to eq(Time.utc(2027, 4, 1, 10, 0))
    expect(event.end_time).to eq(Time.utc(2027, 4, 1, 11, 0))
    # the creator stays; the editor is recorded separately
    expect(event.created_by_id).to eq(creator.id)
    expect(event.updated_by_id).to eq(admin.id)
  end

  it "single publish records the admin as the last editor and keeps the creator" do
    creator = create(:user, :staff)
    event = create(:event, :draft, space: space, created_by: creator)
    log_in!(admin)
    patch publish_admin_event_path(event)
    expect(event.reload).to have_attributes(created_by_id: creator.id, updated_by_id: admin.id)
  end

  it "create POST refuses an event type the calendar does not offer with a message and creates nothing" do
    log_in!(admin)
    expect do
      post admin_events_path, params: {
        event: { event_type: "party", title: "Party", space_id: space.id,
                 utc_start_time: "2027-04-01 10:00", utc_end_time: "2027-04-01 11:00" }
      }
    end.not_to change(Event, :count)
    expect(response).to redirect_to(admin_calendar_index_path)
    expect(flash[:alert]).to eq("Failed to create event: Event type must be one of the types the calendar offers")
  end

  it "update PATCH refuses an event type the calendar does not offer with a message and keeps the stored one" do
    event = create(:event, space: space, title: "Keep-me", event_type: "meeting", created_by: admin)
    log_in!(admin)
    patch admin_event_path(event), params: {
      event: { event_type: "party", title: "Party", space_id: space.id,
               utc_start_time: "2027-04-01 10:00", utc_end_time: "2027-04-01 11:00" }
    }
    expect(response).to redirect_to(admin_calendar_index_path)
    expect(flash[:alert]).to eq("Failed to update event: Event type must be one of the types the calendar offers")
    expect(event.reload).to have_attributes(event_type: "meeting", title: "Keep-me")
  end

  it "create POST leaves the last editor empty" do
    log_in!(admin)
    post admin_events_path, params: {
      event: { event_type: "meeting", space_id: space.id,
               utc_start_time: "2027-04-01 10:00", utc_end_time: "2027-04-01 11:00" }
    }
    expect(Event.order(:id).last).to have_attributes(created_by_id: admin.id, updated_by_id: nil)
  end

  it "copy: blank source range / target date flashes the fill-out-all-fields alert" do
    log_in!(admin)
    post copy_admin_events_path, params: { space_id: space.id }
    expect(flash[:alert]).to eq("Please fill out all fields before copying.")
  end

  describe "delete_with_scope", mutant_expression: "Admin::EventsController#delete_with_scope" do
    it "delete_with_scope: non-recurring event simply destroyed" do
      event = create(:event, space: space)
      log_in!(admin)
      delete delete_with_scope_admin_event_path(event)
      expect(flash[:notice]).to eq("Event deleted.")
      expect(Event.find_by(id: event.id)).to be_nil
    end

    it "delete_with_scope single: a recurring event without a start_date is NOT deleted and flashes an alert" do
      recurring = create(:event, :recurring, space: space)
      log_in!(admin)
      delete delete_with_scope_admin_event_path(recurring), params: { scope: "single" }
      expect(flash[:alert]).to eq("Start date is required.")
      expect(Event.exists?(recurring.id)).to be(true)
    end

    %w[single following].each do |scope|
      it "delete_with_scope #{scope}: a series whose repeat cannot be read is kept as it is, with an alert" do
        recurring = create(:event, :recurring, space: space)
        recurring.update_column(:recurrence_rule, "RRULE:FREQ=NOPE")
        log_in!(admin)

        opened = recurring.start_time.utc.iso8601
        delete delete_with_scope_admin_event_path(recurring), params: { scope: scope, start_date: opened }

        expect(response).to have_http_status(:redirect)
        expect(flash[:alert]).to eq("Failed to update event: Recurrence rule #{RecurrenceRuleValidator::UNPARSEABLE}")
        expect(recurring.reload.recurrence_rule).to eq("RRULE:FREQ=NOPE")
      end
    end

    it "delete_with_scope all: a series whose repeat cannot be read is deleted whole" do
      recurring = create(:event, :recurring, space: space)
      recurring.update_column(:recurrence_rule, "RRULE:FREQ=NOPE")
      log_in!(admin)

      delete delete_with_scope_admin_event_path(recurring), params: { scope: "all" }

      expect(flash[:notice]).to eq("Event series deleted.")
      expect(Event).not_to exist(recurring.id)
    end

    it "delete_with_scope: unknown scope flashes error" do
      recurring = create(:event, :recurring, space: space)
      log_in!(admin)
      delete delete_with_scope_admin_event_path(recurring), params: { scope: "bogus" }
      expect(flash[:alert]).to eq("Invalid delete scope: bogus")
    end

    it "delete_with_scope: all scope nukes the series" do
      recurring = create(:event, :recurring, space: space)
      log_in!(admin)
      delete delete_with_scope_admin_event_path(recurring), params: { scope: "all" }
      expect(flash[:notice]).to eq("Event series deleted.")
      expect(Event.find_by(id: recurring.id)).to be_nil
    end

    it "delete_with_scope single: a series the model refuses to save is kept, with its message" do
      recurring = create(:event, :recurring, space: space)
      recurring.update_column(:recurrence_rule, "RRULE:FREQ=HOURLY")
      log_in!(admin)

      delete delete_with_scope_admin_event_path(recurring),
             params: { scope: "single", start_date: recurring.start_time.utc.iso8601 }

      expect(flash[:alert]).to start_with("Failed to update event: Recurrence rule")
      expect(recurring.reload.recurrence_rule).to eq("RRULE:FREQ=HOURLY")
    end
  end
end
