# frozen_string_literal: true

require "rails_helper"

# Contract: doc/api/v1/shifts.md
RSpec.describe "GET /api/v1/spaces/:id/shifts", type: :request,
                                                mutant_expression: ["Api::V1::ShiftsController*",
                                                                    "Api::V1::ShiftsController#index",
                                                                    "Api::V1::ShiftEventSerializer*"] do
  let(:json_headers) { { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" } }
  let(:admin) { create(:user, :admin) }
  let(:staff) { create(:user, :staff) }
  let(:regular) { create(:user) }
  let!(:space) { create(:space) }
  let(:other_space) { create(:space) }
  let(:t0) { Time.utc(2026, 11, 2, 14) } # a Monday

  def body = response.parsed_body
  def error = body["error"]
  def auth(user) = { "Authorization" => "Bearer #{ApiAccessToken.issue(user).first}" }
  def shifts(query = {}, id: space.id, as: staff)
    get "/api/v1/spaces/#{id}/shifts", params: query, headers: json_headers.merge(as ? auth(as) : {})
  end
  before { StaffSpace.find_or_create_by!(user: staff, space: space) }

  def window = { start: (t0 - 1.day).iso8601, end: (t0 + 7.days).iso8601 }
  def shift(attrs = {}) = create(:event, { space: space, event_type: "shift", title: "Shift", start_time: t0, end_time: t0 + 2.hours }.merge(attrs))

  # the model refuses these rules now; insert them as legacy rows exist
  def stored_shift(rule, attrs = {})
    shift(attrs).tap { |e| e.update_column(:recurrence_rule, rule) }
  end

  it "401s a guest and 403s a regular user" do
    shifts(window, as: nil)
    expect(response).to have_http_status(:unauthorized)
    shifts(window, as: regular)
    expect(response).to have_http_status(:forbidden)
    expect(error["code"]).to eq("forbidden")
  end

  it "lists a space's shifts for staff who are not assigned to it, and for an admin" do
    create(:event, space: other_space, event_type: "shift", title: "Shift", start_time: t0, end_time: t0 + 1.hour)
    shifts(window, id: other_space.id)
    expect(response).to have_http_status(:ok)
    expect(body.size).to eq(1)
    shifts(window, id: other_space.id, as: admin)
    expect(response).to have_http_status(:ok)
    expect(body.size).to eq(1)
  end

  it "lists published shifts with the exact keys, for staff and admin" do
    a = create(:user, :staff, name: "Ann Staff")
    b = create(:user, :staff, name: "Bob Staff")
    StaffSpace.find_or_create_by!(user: a, space: space).update_columns(color: "#ff0000")
    ev = shift(description: "Front desk")
    EventAssignment.create!(event: ev, user: a)
    EventAssignment.create!(event: ev, user: b)
    [staff, admin].each do |caller|
      shifts(window, as: caller)
      expect(response).to have_http_status(:ok)
      expect(body.size).to eq(1)
      row = body.first
      expect(row.keys).to eq(%w[id title start end allDay extendedProps])
      expect(row["extendedProps"].keys).to eq(%w[eventType description background])
      expect(row).to include("id" => "event-#{ev.id}", "title" => "Shift for Ann Staff, Bob Staff", "allDay" => false)
      expect(row["start"]).to eq(t0.in_time_zone.iso8601)
      expect(row["end"]).to eq((t0 + 2.hours).in_time_zone.iso8601)
      expect(row["extendedProps"]).to include("eventType" => "shift", "description" => "Front desk")
      expect(row["extendedProps"]["background"]).to eq("linear-gradient(to right, #ff0000 0.0%, #ff0000 50.0%, #3788d8 50.0%, #3788d8 100.0%);")
    end
    expect(response.body).not_to include(a.email)
  end

  it "uses the default colour for an unassigned shift" do
    shift
    shifts(window)
    expect(body.first["extendedProps"]["background"]).to eq("#3788d8")
  end

  it "excludes drafts, other event types, other spaces and events outside the window" do
    keep = shift
    shift(draft: true)
    create(:event, space: space, event_type: "meeting", start_time: t0, end_time: t0 + 1.hour)
    create(:event, space: other_space, event_type: "shift", start_time: t0, end_time: t0 + 1.hour)
    shift(start_time: t0 + 30.days, end_time: t0 + 30.days + 1.hour)
    shift(start_time: t0 - 2.days, end_time: t0 + 1.hour) # straddles the window start: legacy needs it fully inside
    shifts(window)
    expect(body.map { |r| r["id"] }).to eq(["event-#{keep.id}"])
  end

  it "filters by user_id and leaves the other assignees in the title" do
    a = create(:user, :staff, name: "Ann Staff")
    b = create(:user, :staff, name: "Bob Staff")
    mine = shift
    EventAssignment.create!(event: mine, user: a)
    EventAssignment.create!(event: mine, user: b)
    theirs = shift(start_time: t0 + 1.day, end_time: t0 + 1.day + 1.hour)
    EventAssignment.create!(event: theirs, user: b)
    shifts(window.merge(user_id: a.id))
    expect(body.map { |r| r["id"] }).to eq(["event-#{mine.id}"])
    expect(body.first["title"]).to eq("Shift for Ann Staff, Bob Staff")
    shifts(window.merge(user_id: 0))
    expect(body).to eq([])
  end

  it "expands a recurring shift into its occurrences in the window" do
    ev = shift(recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4")
    shifts({ start: t0.iso8601, end: (t0 + 15.days).iso8601 })
    expect(body.map { |r| r["id"] }).to eq([t0, t0 + 7.days, t0 + 14.days].map { |t| "event-#{ev.id}-#{t.to_i}" })
    expect(body.map { |r| r["start"] }).to eq([t0, t0 + 7.days, t0 + 14.days].map { |t| t.in_time_zone.iso8601 })
    expect(body.first["end"]).to eq((t0 + 2.hours).in_time_zone.iso8601)
  end

  it "lists an occurrence that starts exactly when the window ends" do
    ev = shift(recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4")
    shifts({ start: t0.iso8601, end: (t0 + 7.days).iso8601 })
    expect(body.map { |r| r["id"] }).to eq([t0, t0 + 7.days].map { |t| "event-#{ev.id}-#{t.to_i}" })
  end

  it "leaves out an occurrence removed from the series with an EXDATE" do
    ev = shift(recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4\nEXDATE:#{(t0 + 7.days).utc.strftime('%Y%m%dT%H%M%SZ')}")
    shifts({ start: t0.iso8601, end: (t0 + 15.days).iso8601 })
    expect(body.map { |r| r["id"] }).to eq([t0, t0 + 14.days].map { |t| "event-#{ev.id}-#{t.to_i}" })
    expect(body.first.keys).to eq(%w[id title start end allDay extendedProps])
  end

  it "does not query per event" do
    users = create_list(:user, 3, :staff)
    4.times do |i|
      ev = shift(start_time: t0 + i.hours, end_time: t0 + i.hours + 30.minutes)
      users.each { |u| EventAssignment.create!(event: ev, user: u) }
    end
    token = auth(staff)
    statements = capture_queries(ignore: [], cached: true) do
      get "/api/v1/spaces/#{space.id}/shifts", params: window, headers: json_headers.merge(token)
    end
    count = statements.grep(/FROM "(events|event_assignments|users|staff_spaces)"/).size
    expect(body.size).to eq(4)
    expect(count).to be <= 8 # token user, space, assignment check, events, assignments, users, staff_spaces, + slack
  end

  describe "the refusals of the query, word for word" do
    def fields_for(query)
      shifts(query)
      expect(response).to have_http_status(:unprocessable_content)
      expect(error.slice("code", "message")).to eq("code" => "validation_failed", "message" => "Validation failed")
      error["fields"]
    end

    it "says which end of the window is missing, blank or not there" do
      expect(fields_for({})).to eq("start" => ["is required"], "end" => ["is required"])
      expect(fields_for(start: "", end: "  ")).to eq("start" => ["is required"], "end" => ["is required"])
      expect(fields_for(end: window[:end])).to eq("start" => ["is required"])
      expect(fields_for(start: window[:start])).to eq("end" => ["is required"])
    end

    it "refuses a date-time that is not ISO 8601, is a list or is a hash" do
      iso = ["must be an ISO 8601 date-time"]
      expect(fields_for(start: "yesterday", end: "2026-11-02")).to eq("start" => iso, "end" => iso)
      expect(fields_for(start: [window[:start]], end: { at: window[:end] })).to eq("start" => iso, "end" => iso)
    end

    it "says the end is before the start, or the range too long" do
      expect(fields_for(start: t0.iso8601, end: (t0 - 1.second).iso8601)).to eq("end" => ["must not be before start"])
      fields = fields_for(start: t0.iso8601, end: (t0 + 101.days).iso8601)
      expect(fields).to eq("end" => ["range must be at most 100 days"])
    end

    it "accepts a window that ends when it starts" do
      shifts({ start: t0.iso8601, end: t0.iso8601 })
      expect(response).to have_http_status(:ok)
      expect(body).to eq([])
    end

    it "reads a user_id with a leading zero as that id" do
      mine = shift
      ann = create(:user, :staff)
      EventAssignment.create!(event: mine, user: ann)
      shift(start_time: t0 + 1.day, end_time: t0 + 1.day + 1.hour)
      shifts(window.merge(user_id: "0#{ann.id}"))
      expect(body.map { |r| r["id"] }).to eq(["event-#{mine.id}"])
    end

    it "refuses a user_id that is not a plain id" do
      ["abc", "12abc", "a12", "-1", "1\n", "1" * 19, ["1"], { id: "1" }].each do |raw|
        expect(fields_for(window.merge(user_id: raw))).to eq({ "user_id" => ["must be a user id"] }), raw.inspect
      end
    end

    it "filters by no user when user_id is empty, and takes one of 18 digits" do
      only = shift
      shifts(window.merge(user_id: ""))
      expect(response).to have_http_status(:ok)
      expect(body.map { |r| r["id"] }).to eq(["event-#{only.id}"])
      shifts(window.merge(user_id: "9" * 18))
      expect(response).to have_http_status(:ok)
      expect(body).to eq([])
    end
  end

  describe "events that are read but not shown" do
    let(:ann) { create(:user, :staff, name: "Ann Staff") }

    def assign(event) = EventAssignment.create!(event: event, user: ann)

    def ended_series
      shift(recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=2", start_time: t0 - 30.days, end_time: t0 - 29.days)
    end

    # Reads of the tables the listing touches while the block runs.
    def queries(&)
      capture_queries(ignore: [], cached: true, &).grep(/FROM "(events|event_assignments|users|staff_spaces)"/).size
    end

    def list_for_staff
      get "/api/v1/spaces/#{space.id}/shifts", params: window, headers: json_headers.merge(auth(staff))
    end

    it "lists nothing for an assigned series that ended before the window" do
      assign(ended_series)
      shifts(window)
      expect(response).to have_http_status(:ok)
      expect(response.body).to eq("[]")
    end

    it "lists nothing for assigned series that all fall outside the window or are refused" do
      assign(ended_series)
      assign(stored_shift("NOT A RULE", start_time: t0 - 3.days, end_time: t0 - 3.days + 1.hour))
      allow(Rails.error).to receive(:report)
      shifts(window)
      expect(response.body).to eq("[]")
    end

    it "shows the events that fall in the window and none of those that do not, with their assignees" do
      assign(ended_series)
      shown = assign(shift).event
      shifts(window)
      expect(body.map { |r| r["id"] }).to eq(["event-#{shown.id}"])
      expect(body.first["title"]).to eq("Shift for Ann Staff")
    end

    it "lists only the events within the item cap and marks the list truncated" do
      stub_const("Api::V1::ShiftEventSerializer::MAX_ITEMS", 2)
      kept = Array.new(2) { |i| shift(start_time: t0 + i.hours, end_time: t0 + i.hours + 20.minutes) }
      kept.each { |event| assign(event) }
      assign(shift(start_time: t0 + 5.hours, end_time: t0 + 6.hours))
      shifts(window)
      expect(body.map { |r| r["id"] }).to eq(kept.map { |e| "event-#{e.id}" })
      expect(response.headers["X-Truncated"]).to eq("true")
    end

    it "keeps the number of queries the same however many events are listed" do
      assign(shift)
      assign(shift(recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=3"))
      small = queries { list_for_staff }
      4.times do |i|
        assign(shift(start_time: t0 + (i + 1).hours, end_time: t0 + (i + 1).hours + 20.minutes))
        assign(shift(recurrence_rule: "RRULE:FREQ=DAILY;COUNT=2", start_time: t0 + (i + 1).minutes))
      end
      large = queries { list_for_staff }
      expect(large).to eq(small)
    end
  end

  it "404s an unknown space and a non-integer id" do
    shifts(window, id: 0)
    expect(response).to have_http_status(:not_found)
    shifts(window, id: "abc")
    expect(response).to have_http_status(:not_found)
  end

  it "accepts 100 local days across the autumn clock change and refuses one more" do
    shifts({ start: "2027-08-05T00:00:00-04:00", end: "2027-11-13T00:00:00-05:00" })
    expect(response).to have_http_status(:ok)
    shifts({ start: "2027-08-05T00:00:00-04:00", end: "2027-11-14T00:00:00-05:00" })
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "422s a missing, malformed, reversed or over-long window" do
    shifts({})
    expect(response).to have_http_status(:unprocessable_content)
    expect(error["fields"].keys).to match_array(%w[start end])
    shifts(window.merge(start: "yesterday"))
    expect(response).to have_http_status(:unprocessable_content)
    expect(error["fields"]).to have_key("start")
    shifts(window.merge(end: "2026-13-45T00:00:00Z"))
    expect(response).to have_http_status(:unprocessable_content)
    shifts({ start: (t0 + 1.day).iso8601, end: t0.iso8601 })
    expect(response).to have_http_status(:unprocessable_content)
    expect(error["fields"]).to have_key("end")
    shifts({ start: t0.iso8601, end: (t0 + 101.days).iso8601 })
    expect(response).to have_http_status(:unprocessable_content)
    shifts({ start: t0.iso8601, end: (t0 + 100.days).iso8601 })
    expect(response).to have_http_status(:ok)
    shifts(window.merge(user_id: "abc"))
    expect(response).to have_http_status(:unprocessable_content)
    expect(error["fields"]).to have_key("user_id")
  end

  describe "runaway recurrence rules" do
    let(:wide) { { start: t0.iso8601, end: (t0 + 100.days).iso8601 } }
    let(:red_gradient) { "linear-gradient(to right, #ff0000 0.0%, #ff0000 100.0%);" }

    # Repeat-library steps (one per period of candidates) taken while the block runs. A
    # deterministic bound on expansion work: wall-clock limits failed under gate load.
    def rule_steps
      steps = 0
      allow_any_instance_of(RRule::Frequency).to receive(:advance).and_wrap_original do |m, *args|
        steps += 1
        m.call(*args)
      end
      yield
      steps
    end

    # No stored rule is finer than daily (the validator refuses them), so the series refuses one instead of
    # stepping through it: the failure is reported with the event id and the event is shown once.
    %w[MINUTELY SECONDLY].each do |freq|
      it "refuses a FREQ=#{freq} event without stepping through it, reports it and shows the event once" do
        ev = stored_shift("FREQ=#{freq}")
        allow(Rails.error).to receive(:report).and_call_original
        steps = rule_steps { shifts(wide) }
        expect(response).to have_http_status(:ok)
        expect(body.map { |r| r["id"] }).to eq(["event-#{ev.id}"])
        expect(response.headers["X-Truncated"]).to be_nil
        expect(Rails.error).to have_received(:report)
          .with(kind_of(RecurringSeries::UnsupportedRule), hash_including(handled: true, context: { event_id: ev.id }))
        expect(steps).to eq(0) # refused before the repeat library is touched (unbounded: 144k for MINUTELY)
      end
    end

    it "does not step through a sub-minute rule whose DTSTART is far in the past" do
      stored_shift("FREQ=MINUTELY", start_time: t0 - 2.years, end_time: t0 - 2.years + 1.hour)
      inside = shift(start_time: t0 + 1.hour, end_time: t0 + 2.hours) # the refused series is outside the window, so it is not listed
      steps = rule_steps { shifts({ start: t0.iso8601, end: (t0 + 1.day).iso8601 }) }
      expect(body.map { |r| r["id"] }).to eq(["event-#{inside.id}"])
      expect(steps).to eq(0) # unbounded: ~1M walking from DTSTART
    end

    it "caps the whole response across events and keeps the earliest first" do
      stub_const("Api::V1::ShiftEventSerializer::MAX_ITEMS", 12)
      stub_const("Api::V1::ShiftEventSerializer::MAX_OCCURRENCES_PER_EVENT", 5)
      3.times { |i| stored_shift("FREQ=DAILY", start_time: t0 + i.minutes) }
      steps = rule_steps { shifts(wide) }
      expect(steps).to be <= 30 # 3 events, each stops after its sixth day
      expect(body.size).to eq(12)
      expect(response.headers["X-Truncated"]).to eq("true")
    end

    it "reports a rule it cannot expand (event id only) and falls back to the event once" do
      ev = stored_shift("NOT A RULE")
      allow(Rails.error).to receive(:report).and_call_original
      shifts(window)
      expect(response).to have_http_status(:ok)
      expect(body.map { |r| r["id"] }).to eq(["event-#{ev.id}"])
      expect(Rails.error).to have_received(:report)
        .with(kind_of(StandardError), handled: true, context: { event_id: ev.id }).once
    end

    [
      "RRULE:FREQ=DAILY;UNTIL=20261345T000000Z",
      "RRULE:FREQ=DAILY;UNTIL=20261345",
      "RRULE:FREQ=DAILY;UNTIL=20261231T1200",
      "RRULE:FREQ=DAILY\nEXDATE:20261345T000000Z"
    ].each do |rule|
      it "reports #{rule.inspect} as an unsupported rule and falls back to the event once" do
        ev = stored_shift(rule)
        allow(Rails.error).to receive(:report).and_call_original
        shifts(window)
        expect(response).to have_http_status(:ok)
        expect(body.map { |r| r["id"] }).to eq(["event-#{ev.id}"])
        expect(Rails.error).to have_received(:report)
          .with(kind_of(RecurringSeries::UnsupportedRule), handled: true, context: { event_id: ev.id }).once
      end
    end

    describe "the event an unreadable rule falls back to" do
      let(:bounds) { { start: t0.iso8601, end: (t0 + 2.hours).iso8601 } }

      it "is shown whole when it fills the window exactly, with its title, description and assignee colour" do
        ann = create(:user, :staff, name: "Ann Staff")
        StaffSpace.find_or_create_by!(user: ann, space: space) { |staff_space| staff_space.color = "#ff0000" }
        ev = stored_shift("NOT A RULE", description: "Front desk")
        EventAssignment.create!(event: ev, user: ann)
        allow(Rails.error).to receive(:report)
        shifts(bounds)

        expect(body.size).to eq(1)
        expect(body.first).to include("id" => "event-#{ev.id}", "title" => "Shift for Ann Staff",
                                      "start" => t0.in_time_zone.iso8601,
                                      "end" => (t0 + 2.hours).in_time_zone.iso8601, "allDay" => false)
        expect(body.first["extendedProps"]).to include("eventType" => "shift", "description" => "Front desk",
                                                       "background" => red_gradient)
      end

      it "is left out when it starts before the window or ends after it" do
        stored_shift("NOT A RULE", start_time: t0 - 1.second, end_time: t0 + 1.hour)
        stored_shift("NOT A RULE", start_time: t0 + 1.hour, end_time: t0 + 2.hours + 1.second)
        inside = shift(start_time: t0 + 30.minutes, end_time: t0 + 1.hour) # read as the others are skipped
        allow(Rails.error).to receive(:report)
        shifts(bounds)

        expect(response).to have_http_status(:ok)
        expect(body.map { |r| r["id"] }).to eq(["event-#{inside.id}"])
        expect(Rails.error).to have_received(:report).twice
      end
    end

    describe "the cap on one event" do
      before { stub_const("Api::V1::ShiftEventSerializer::MAX_OCCURRENCES_PER_EVENT", 2) }

      it "lists the first occurrences with the assignees' colour and flags the response as cut short" do
        ann = create(:user, :staff, name: "Ann Staff")
        StaffSpace.find_or_create_by!(user: ann, space: space) { |staff_space| staff_space.color = "#ff0000" }
        ev = stored_shift("FREQ=DAILY")
        EventAssignment.create!(event: ev, user: ann)
        shifts(wide)

        expect(body.map { |r| r["id"] }).to eq([t0, t0 + 1.day].map { |t| "event-#{ev.id}-#{t.to_i}" })
        expect(body.map { |r| r["end"] }).to eq([t0 + 2.hours, t0 + 1.day + 2.hours].map { |t| t.in_time_zone.iso8601 })
        expect(body.map { |r| r["title"] }).to all(eq("Shift for Ann Staff"))
        expect(body.map { |r| r["extendedProps"]["background"] }).to all(eq(red_gradient))
        expect(response.headers["X-Truncated"]).to eq("true")
      end

      it "does not flag an event that has exactly that many occurrences" do
        shift(recurrence_rule: "RRULE:FREQ=DAILY;COUNT=2")
        shifts(wide)

        expect(body.size).to eq(2)
        expect(response.headers).not_to have_key("X-Truncated")
      end

      it "stays flagged when a cut event is followed by one that is not" do
        cut = stored_shift("FREQ=DAILY", start_time: t0)
        whole = shift(recurrence_rule: "RRULE:FREQ=DAILY;COUNT=1", start_time: t0 + 1.minute, end_time: t0 + 1.hour)
        shifts(wide)

        expect(body.map { |r| r["id"] })
          .to eq([t0, t0 + 1.day, t0 + 1.minute].zip([cut, cut, whole]).map { |t, ev| "event-#{ev.id}-#{t.to_i}" })
        expect(response.headers["X-Truncated"]).to eq("true")
      end

      it "stays flagged when a whole event is followed by a cut one" do
        shift(recurrence_rule: "RRULE:FREQ=DAILY;COUNT=1", start_time: t0, end_time: t0 + 1.hour)
        stored_shift("FREQ=DAILY", start_time: t0 + 1.minute)
        shifts(wide)

        expect(body.size).to eq(3)
        expect(response.headers["X-Truncated"]).to eq("true")
      end
    end

    it "does not hide an ArgumentError from the expansion itself: the error page is shown" do
      stored_shift("RRULE:FREQ=DAILY")
      allow(RecurringSeries).to receive(:for_record).and_raise(ArgumentError, "wrong number of arguments")
      shifts(window)
      expect(response).to have_http_status(:internal_server_error)
    end

    it "sends no X-Truncated header and keeps all weekly/daily occurrences otherwise" do
      shift(recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=MO", start_time: t0, end_time: t0 + 1.hour)
      shift(recurrence_rule: "RRULE:FREQ=DAILY;COUNT=3", start_time: t0, end_time: t0 + 1.hour)
      shifts(window.merge(end: (t0 + 27.days).iso8601))
      expect(response.headers).not_to have_key("X-Truncated")
      expect(body.size).to eq(4 + 3)
    end
  end

  describe "assignee colours, order and flags of the listed shifts" do
    let(:ann) { create(:user, :staff, name: "Ann Staff") }
    let(:bob) { create(:user, :staff, name: "Bob Staff") }

    def colour(user, color) = StaffSpace.find_or_create_by!(user: user, space: space).update!(color: color)

    # the model fills a blank colour in on save, but the column allows NULL and blanks, so older rows can have one
    def blank_colour(user)
      StaffSpace.find_or_create_by!(user: user, space: space)
                .update_columns(color: "") # rubocop:disable Rails/SkipsModelValidations -- a blank colour the model would fill in on save
    end
    def background = body.first["extendedProps"]["background"]

    # event_assignments.user_id has no NOT NULL constraint, so legacy rows without a user can exist
    def assign_nobody(event) = EventAssignment.new(event: event).save!(validate: false)

    it "uses the default colour for an assignee whose colour is blank" do
      blank_colour(ann)
      EventAssignment.create!(event: shift, user: ann)
      shifts(window)
      expect(background).to eq("linear-gradient(to right, #3788d8 0.0%, #3788d8 100.0%);")
    end

    it "uses the colours of the space's own staff only" do
      colour(ann, "#ff0000")
      StaffSpace.create!(user: bob, space: other_space, color: "#00ff00")
      ev = shift
      EventAssignment.create!(event: ev, user: ann)
      EventAssignment.create!(event: ev, user: bob)
      shifts(window)
      expect(background).to eq("linear-gradient(to right, #ff0000 0.0%, #ff0000 50.0%, #3788d8 50.0%, #3788d8 100.0%);")
    end

    it "gives an assignment without a user no stripe" do
      colour(ann, "#ff0000")
      ev = shift
      assign_nobody(ev)
      EventAssignment.create!(event: ev, user: ann)
      shifts(window)
      expect(background).to eq("linear-gradient(to right, #ff0000 0.0%, #ff0000 100.0%);")
    end

    it "uses the default colour for a shift whose only assignment has no user" do
      assign_nobody(shift)
      shifts(window)
      expect(response).to have_http_status(:ok)
      expect(background).to eq("#3788d8")
    end

    it "flags a shift that fills a whole day as all-day and one that does not as not all-day" do
      day = t0.in_time_zone.beginning_of_day
      full = shift(start_time: day + 2.days, end_time: day + 3.days)
      part = shift(start_time: day + 2.days, end_time: day + 2.days + 12.hours)
      shifts(window)
      expect(body.to_h { |r| [r["id"], r["allDay"]] }).to eq("event-#{full.id}" => true, "event-#{part.id}" => false)
    end

    it "lists shifts by start time, then by creation, whatever the order they were stored in" do
      late = shift(start_time: t0 + 3.hours, end_time: t0 + 4.hours)
      first = shift(start_time: t0 + 1.hour, end_time: t0 + 2.hours)
      same_a = shift(start_time: t0 + 2.hours, end_time: t0 + 3.hours)
      same_b = shift(start_time: t0 + 2.hours, end_time: t0 + 3.hours)
      same_a.update!(description: "Edited after the other was created")
      shifts(window)
      expect(body.map { |r| r["id"] }).to eq([first, same_a, same_b, late].map { |e| "event-#{e.id}" })
    end

    it "shows a shift with an empty recurrence rule once, as a one-off event, without reporting a rule error" do
      ev = shift(recurrence_rule: "")
      allow(Rails.error).to receive(:report)
      shifts(window)
      expect(body.map { |r| r["id"] }).to eq(["event-#{ev.id}"])
      expect(Rails.error).not_to have_received(:report)
    end
  end
end
