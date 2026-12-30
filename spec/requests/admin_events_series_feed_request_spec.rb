# frozen_string_literal: true

require "rails_helper"

# What the admin calendar's event feed says of a repeating event, whatever days of it are asked for.
RSpec.describe "Admin events feed: a repeating event", type: :request,
  mutant_expression: "Admin::EventsController#json" do
  let(:zone) { ActiveSupport::TimeZone["America/Toronto"] }
  let(:space) { create(:space) }
  let(:yara) { create(:user, :staff, name: "Yara Yellow") }
  let(:gus) { create(:user, :staff, name: "Gus Green") }
  let(:week) { { start: "2027-04-11T00:00:00", end: "2027-04-18T00:00:00" } }

  before do
    create(:staff_space, user: yara, space: space, color: "#ffd700")
    create(:staff_space, user: gus, space: space, color: "#90ee90")
    sign_in_as(:admin)
  end

  def daily(title, **attrs)
    create(:event, { space: space, title: title, event_type: "meeting", description: "Agenda", draft: true,
                     start_time: zone.local(2027, 3, 1, 9), end_time: zone.local(2027, 3, 1, 10),
                     recurrence_rule: "DTSTART:20270301T140000Z\nRRULE:FREQ=DAILY" }.merge(attrs)).tap do |event|
      [yara, gus].each { |user| create(:event_assignment, event: event, user: user) }
    end
  end

  def rows
    get json_admin_events_path(id: space.id), params: week
    expect(response).to have_http_status(:ok)
    response.parsed_body.flat_map { |group| group["events"] }
  end

  it "sends the event's id, title, staff and colours, the same on every row of it" do
    event = daily("Standup")

    said = rows.map do |row|
      row.slice("id", "title", "allDay").merge(row["extendedProps"].except("series", "occurrenceStart"))
    end

    expect(said.uniq).to eq([{
      "id" => "event-#{event.id}", "title" => "✎ Standup", "allDay" => false, "name" => "Meeting", "draft" => true,
      "description" => "Agenda", "eventType" => "meeting", "titleAlone" => "✎ Standup", "hours" => 1.0,
      "trainingId" => nil, "language" => nil, "course_name" => nil,
      "assignedUsers" => [{ "id" => yara.id, "name" => "Yara Yellow" }, { "id" => gus.id, "name" => "Gus Green" }],
      "background" => "linear-gradient(to right, #ffd700 0.0%, #ffd700 50.0%, " \
                      "#90ee90 50.0%, #90ee90 100.0%); opacity: 0.8;"
    }])
  end

  it "sends nothing of another space" do
    ours = daily("Standup")
    create(:event, space: create(:space), title: "Elsewhere", start_time: zone.local(2027, 4, 12, 9),
                   end_time: zone.local(2027, 4, 12, 10))

    expect(rows.map { |row| row["id"] }.uniq).to eq(["event-#{ours.id}"])
  end

  it "reads the feed in a number of queries that grows neither with the series nor with their days" do
    daily("First")
    rows # warm up
    few = count_queries { rows }
    %w[Second Third Fourth].each { |title| daily(title) }

    expect(count_queries { rows }).to eq(few)
  end
end
