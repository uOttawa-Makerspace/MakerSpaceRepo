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
  let(:rule) { "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO" }
  let(:space) { create(:space) }
  # Monday 5 April 2027, 10:00 to 11:00 Toronto time.
  let(:event) do
    create(:event, space: space, title: "Kept", start_time: Time.utc(2027, 4, 5, 14),
                   end_time: Time.utc(2027, 4, 5, 15))
  end
  let!(:taken_off) { create(:event_assignment, event: event).user_id }
  let!(:unseen) { create(:event_assignment, event: event).user_id }
  let(:added) { create(:user, :staff).id }

  def save(attributes = { title: "New" }, shown: [taken_off], **options)
    event.update_with_staff!(attributes, Event::StaffChoice.new(chosen: [added], shown: shown), **options)
  end

  def stored = Event.find(event.id)

  def people = EventAssignment.where(event_id: event.id).pluck(:user_id)

  it "saves the event, takes off who was shown and is no longer chosen, and adds the new one" do
    other = create(:event_assignment).event

    expect(save).to be(true)

    expect(stored.title).to eq("New")
    expect(people).to contain_exactly(unseen, added)
    expect(other.event_assignments.count).to eq(1)
  end

  it "takes a page that does not say whom it showed to have shown the staff of the space" do
    create(:staff_space, user: User.find(taken_off), space: space)

    save(shown: nil)

    expect(people).to contain_exactly(unseen, added)
  end

  it "saves from the dialog of a single entry, which may make it repeat" do
    expect(save({ recurrence_rule: rule })).to be(true)
    expect(stored.recurrence_rule).to eq(rule)
  end

  it "keeps the event and its people for another day than the one opened" do
    expect(save(opened: Time.utc(2027, 4, 12, 14))).to be(false)

    expect(stored.title).to eq("Kept")
    expect(people).to contain_exactly(taken_off, unseen)
  end

  it "does not make an entry a series again through All events" do
    expect(save({ recurrence_rule: rule }, series: true)).to be(false)

    expect(stored.recurrence_rule).to be_nil
    expect(people).to contain_exactly(taken_off, unseen)
  end
end
