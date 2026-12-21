# frozen_string_literal: true

require "rails_helper"

# What Google is sent after an admin saves an event: the start, the end and the recurrence lines of the update the
# push job makes. Google is stubbed at the HTTP boundary. Google counts a series' start as an occurrence even when its
# rule does not make it, so a series is sent starting at its first occurrence.
RSpec.describe "Admin::EventsController Google payload of a series",
  type: :request,
  mutant_expression: ["GoogleCalendar::EventPayload*", "RecurringSeries#first_occurrence"] do
  include SpacesSpecHelpers
  include ActiveJob::TestHelper

  let(:space) { create(:space) }
  let(:calendar_id) { "c_hbktsseobsqd92u5rufsjbcok8@group.calendar.google.com" }
  let(:sent) { [] }

  before do
    travel_to Time.utc(2027, 3, 1, 12)
    sign_in_as(:admin)
    stub_request(:put, %r{\Ahttps://www\.googleapis\.com/calendar/v3/calendars/#{Regexp.escape(calendar_id)}/events/abc123})
      .to_return do |request|
        sent << JSON.parse(request.body)
        { status: 200, body: "{}", headers: { "Content-Type" => "application/json" } }
      end
  end

  def event_at(start, rule = nil)
    create(:event, space: space, google_event_id: "abc123", start_time: start, end_time: start + 1.hour,
                   recurrence_rule: rule)
  end

  def save(event, start, rule: nil, scope: "all")
    patch admin_event_path(event), params: {
      update_scope: scope,
      event: { event_type: "meeting", title: "Lab", space_id: space.id, utc_start_time: start.iso8601,
               utc_end_time: (start + 1.hour).iso8601, recurrence_rule: rule }
    }
    perform_enqueued_jobs
  end

  # The start and end of the last update sent, and its recurrence lines.
  def pushed
    start, finish, recurrence = sent.last.values_at("start", "end", "recurrence")
    [start["dateTime"], finish["dateTime"], recurrence]
  end

  it "sends a one-off event at its own times" do
    event = event_at(Time.utc(2027, 3, 8, 15))
    save(event, Time.utc(2027, 3, 9, 15), scope: nil)
    expect(pushed).to eq(["2027-03-09T10:00:00-05:00", "2027-03-09T11:00:00-05:00", nil])
  end

  it "sends an unchanged weekly series from its start" do
    event = event_at(Time.utc(2027, 3, 8, 15), "DTSTART:20270308T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO")
    save(event, Time.utc(2027, 3, 8, 15), rule: "DTSTART:20270308T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO")
    expect(pushed).to eq(["2027-03-08T10:00:00-05:00", "2027-03-08T11:00:00-05:00", ["RRULE:FREQ=WEEKLY;BYDAY=MO"]])
  end

  it "starts a Monday series moved to Wednesdays on the first Wednesday, not on the old Monday" do
    event = event_at(Time.utc(2027, 3, 8, 15), "DTSTART:20270308T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO")
    save(event, Time.utc(2027, 3, 8, 15), rule: "DTSTART:20270308T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=WE")
    expect(pushed).to eq(["2027-03-10T10:00:00-05:00", "2027-03-10T11:00:00-05:00", ["RRULE:FREQ=WEEKLY;BYDAY=WE"]])
  end

  it "keeps the Toronto time of day when the first occurrence of the new weekday is after the clocks change" do
    event = event_at(Time.utc(2027, 3, 12, 15), "DTSTART:20270312T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=FR")
    save(event, Time.utc(2027, 3, 12, 15), rule: "DTSTART:20270312T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=2")
    expect(pushed).to eq(["2027-03-15T10:00:00-04:00", "2027-03-15T11:00:00-04:00",
                          ["RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=2"]])
  end
end
