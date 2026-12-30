# frozen_string_literal: true

require "rails_helper"

RSpec.describe Event, "#sync_to_google_later" do
  let(:event) { create(:event, draft: false) }

  def asked = GoogleCalendar::PendingChange.where(event_id: event.id).pluck(:action, :google_event_id, :calendar_id)

  it "asks for a push of a published event" do
    event.sync_to_google_later

    expect(asked.map(&:first)).to eq(["push"])
  end

  it "asks for the removal of the copy of a destroyed event" do
    event.update_columns(google_event_id: "copy-1", google_calendar_id: "staff@example.com")
    event.destroy!

    event.sync_to_google_later

    expect(asked).to eq([%w[remove copy-1 staff@example.com]])
  end

  it "reads the event again, past the query cache, so that one published meanwhile is pushed" do
    event.update_columns(draft: true)

    Event.cache do
      Event.find(event.id)
      # on the connection itself, which leaves the cache as it was
      Event.connection.raw_connection.exec("UPDATE events SET draft = FALSE WHERE id = #{event.id.to_i}")
      event.sync_to_google_later
    end

    expect(asked.map(&:first)).to eq(["push"])
  end

  it "asks for nothing of an event that somebody else deleted" do
    Event.where(id: event.id).delete_all

    event.sync_to_google_later

    expect(asked).to be_empty
  end
end

RSpec.describe Event, "#update_with_staff!" do
  it "saves from the dialog of a single entry, which may make it repeat" do
    event = create(:event, start_time: Time.utc(2027, 4, 5, 14), end_time: Time.utc(2027, 4, 5, 15))
    rule = "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO"

    saved = event.update_with_staff!({ recurrence_rule: rule }, Event::StaffChoice.new(chosen: [], shown: []))

    expect(saved).to be(true)
    expect(Event.find(event.id).recurrence_rule).to eq(rule)
  end
end
