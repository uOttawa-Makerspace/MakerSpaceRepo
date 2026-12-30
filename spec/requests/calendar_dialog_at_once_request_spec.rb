# frozen_string_literal: true

require "rails_helper"

# A dialog's save while another one, on a second connection, holds the same entry (spec/support/held_write.rb): the
# save has read the entry as it was before, and must judge what it writes against what is stored once it has the row.
RSpec.describe "Calendar dialog saves at the same moment as another",
               type: :request,
               mutant_expression: ["Reschedulable*", "Reschedulable#update_from_dialog!",
                                   "Reschedulable#write_over", "RecurrenceRule#moved_to",
                                   "Event.publish_drafts", "Event#publish",
                                   "Event#unpublish", "Admin::Events::PublicationsController#destroy",
                                   "Event.destroy_drafts!"] do
  self.use_transactional_tests = false

  # Declared above the let!s, so it runs first: the cleanup finds the rows by id (spec/support/created_rows_mark.rb).
  before { mark_ids(GoogleCalendar::PendingChange, EventAssignment, Event, Training, Skill, StaffUnavailability, User, Space) }
  let!(:admin) { create(:user, :admin) }
  let!(:space) { create(:space) }

  before do
    block_external_http!
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
  end

  after { delete_created_since_mark(GoogleCalendar::PendingChange, EventAssignment, Event, Training, Skill, StaffUnavailability, User, Space) }

  let(:turbo) { { "Accept" => "text/vnd.turbo-stream.html" } }
  # Mondays at 10:00 Toronto time from 5 April 2027.
  let(:rule) { "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO" }
  let(:starts) { { start_time: Time.utc(2027, 4, 5, 14), end_time: Time.utc(2027, 4, 5, 15) } }
  let(:cut) { "#{rule};UNTIL=20270420T035959Z\nEXDATE:20270412T140000Z" }
  let(:at_eleven) do
    "DTSTART;TZID=America/Toronto:20270405T110000\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270420T035959Z\n" \
      "EXDATE:20270412T150000Z"
  end
  let(:eleven) { { utc_start_time: "2027-04-05T15:00:00Z", utc_end_time: "2027-04-05T16:00:00Z" } }
  let(:ten) { { utc_start_time: "2027-04-05T14:00:00Z", utc_end_time: "2027-04-05T15:00:00Z" } }

  def series_of(model)
    attributes = { recurrence_rule: rule, **starts }
    return create(:event, space: space, created_by: admin, draft: true, **attributes) if model == Event

    create(:staff_unavailability, user: admin, **attributes)
  end

  # "Update all events" from a page that read the series before `meanwhile` was written, with the repeat left alone.
  def save_all_while(record, meanwhile, times:, repeat: rule, **extra)
    path, fields = dialog_of(record, times, repeat)
    other = -> { record.class.where(id: record.id).update_all(meanwhile) }
    while_another_writes(other) do
      patch path, params: { **fields, update_scope: "all", keep_series_repeat: "1", **extra }, headers: turbo
    end
    record.class.uncached { record.class.find(record.id) }
  end

  def dialog_of(record, times, repeat = rule)
    fields = { title: "Renamed", recurrence_rule: repeat, **times }
    return [staff_unavailability_path(record), { staff_unavailability: fields }] unless record.is_a?(Event)

    [admin_event_path(record), { event: fields.merge(event_type: "meeting", space_id: space.id) }]
  end

  [Event, StaffUnavailability].each do |model|
    # Each save alone ends after it starts: the other one ends the entry at 10:30, this one only starts it at 10:45.
    # A dialog of a single entry posts its own start and no repeat mark.
    it "refuses to leave #{model.name} ending before it starts" do
      record = if model == Event
                 create(:event, space: space, created_by: admin, draft: true, **starts)
               else
                 create(:staff_unavailability, user: admin, **starts)
               end
      shortened = { end_time: Time.utc(2027, 4, 5, 14, 30) }
      path, fields = dialog_of(record, { utc_start_time: "2027-04-05T14:45:00Z", utc_end_time: ten[:utc_end_time] })
      fields.values.first[:recurrence_rule] = ""

      while_another_writes(-> { model.where(id: record.id).update_all(shortened) }) do
        patch path, params: { **fields, start_date: ten[:utc_start_time] }, headers: turbo
      end

      saved = model.uncached { model.find(record.id) }
      expect(saved).to have_attributes(title: record.title, start_time: starts[:start_time], **shortened)
      expect(response.body).to include(I18n.t("errors.calendar.times_changed"))
    end

    describe "of a series of #{model.model_name.human(count: 2)}" do
      let!(:record) { series_of(model) }

      it "keeps the end and the days taken out that were saved meanwhile" do
        saved = save_all_while(record, { recurrence_rule: cut }, times: ten, keep_series_times: "1")

        expect(saved).to have_attributes(title: "Renamed", recurrence_rule: cut)
      end

      it "refuses changed times when the series was moved meanwhile" do
        moved = { recurrence_rule: at_eleven, start_time: Time.utc(2027, 4, 5, 15), end_time: Time.utc(2027, 4, 5, 16) }
        to_noon = { utc_start_time: "2027-04-12T14:00:00Z", utc_end_time: "2027-04-12T16:00:00Z" }

        saved = save_all_while(record, moved, times: to_noon, start_date: "2027-04-19T14:00:00Z")

        expect(saved).to have_attributes(title: record.title, **moved)
        expect(response.body).to include(I18n.t("calendar_dialog.entry_changed"))
      end

      it "does not make an entry a series again that was made a single one meanwhile" do
        saved = save_all_while(record, { recurrence_rule: nil }, times: ten, keep_series_times: "1",
                                                                  keep_series_repeat: "0", repeat: cut)

        expect(saved).to have_attributes(title: record.title, recurrence_rule: nil)
        expect(response.body).to include(I18n.t("calendar_dialog.entry_changed"))
      end

      it "moves the stored repeat to a new clock time" do
        saved = save_all_while(record, { recurrence_rule: cut }, times: eleven)

        expect(saved).to have_attributes(title: "Renamed", recurrence_rule: at_eleven,
                                         start_time: Time.utc(2027, 4, 5, 15), end_time: Time.utc(2027, 4, 5, 16))
      end

      it "keeps the times saved meanwhile when the dialog left its own alone" do
        moved = { recurrence_rule: at_eleven, start_time: Time.utc(2027, 4, 5, 15), end_time: Time.utc(2027, 4, 5, 16) }

        saved = save_all_while(record, moved, times: ten, keep_series_times: "1")

        expect(saved).to have_attributes(title: "Renamed", **moved)
      end
    end
  end

  it "refuses inside the dialog a save of an event deleted while it ran" do
    record = create(:event, space: space, created_by: admin, draft: true, **starts)
    fields = { title: "Renamed", event_type: "meeting", space_id: space.id, **ten }

    while_another_writes(-> { Event.where(id: record.id).delete_all }) do
      patch admin_event_path(record), params: { event: fields, keep_series_times: "1" }, headers: turbo
    end

    expect(response.body).to include(I18n.t("calendar_dialog.entry_gone"))
    expect(Event.uncached { Event.where(id: record.id).exists? }).to be(false)
  end

  describe "a training event whose training is taken out as it is published" do
    let(:training) { create(:training) }
    let(:record) do
      create(:event, space: space, created_by: admin, draft: true, event_type: "training", training: training, **starts)
    end

    it "is not saved without one when the publish was first" do
      fields = { title: "Renamed", event_type: "training", space_id: space.id, training_id: "", **ten }
      record

      while_another_writes(-> { Event.where(id: record.id).update_all(draft: false) }) do
        patch admin_event_path(record), params: { event: fields, keep_series_times: "1" }, headers: turbo
      end

      expect(Event.uncached { Event.find(record.id) }).to have_attributes(draft: false, training_id: training.id)
    end

    it "is not published when the save was first" do
      record

      while_another_writes(-> { Event.where(id: record.id).update_all(training_id: nil) }) do
        patch publish_admin_event_path(record), headers: turbo
      end

      expect(Event.uncached { Event.find(record.id) }).to have_attributes(draft: true, training_id: nil)
    end
  end

  it "publishes the other drafts when one of them is deleted while the range is published" do
    gone, kept = create_list(:event, 2, space: space, created_by: admin, draft: true, **starts)
    range = Time.utc(2027, 4, 1)...Time.utc(2027, 5, 1)

    published, failed = while_another_writes(-> { Event.where(id: gone.id).delete_all }) do
      Event.publish_drafts(space.id, range, by: admin)
    end

    expect([published, failed]).to eq([[kept], []])
    expect(Event.uncached { Event.find(kept.id) }.draft).to be(false)
  end

  { "keeps a draft published" => ->(id) { Event.where(id: id).update_all(draft: false) },
    "leaves out a draft deleted" => ->(id) { Event.where(id: id).delete_all } }.each do |label, meanwhile|
    it "#{label} while the shown range's drafts are deleted, and deletes the others" do
      first, other = create_list(:event, 2, space: space, created_by: admin, draft: true, **starts)
      range = Time.utc(2027, 4, 1)...Time.utc(2027, 5, 1)

      copies = while_another_writes(-> { meanwhile.call(first.id) }) { Event.destroy_drafts!(space.id, range) }

      expect(copies.map(&:event_id)).to eq([other.id])
      expect(Event.uncached { Event.where(id: other.id).exists? }).to be(false)
      stored = Event.uncached { Event.where(id: first.id).pluck(:draft) }
      expect(stored).to eq(label.start_with?("keeps") ? [false] : [])
    end
  end

  it "takes back a publish made while the event was being unpublished, and asks Google to remove its copy" do
    record = create(:event, space: space, created_by: admin, draft: true, **starts)
    publish = -> { Event.where(id: record.id).update_all(draft: false, google_event_id: "abc123") }

    while_another_writes(publish) { delete admin_event_publication_path(record), headers: turbo }

    expect(Event.uncached { Event.find(record.id) }).to have_attributes(draft: true, google_event_id: nil)
    expect(GoogleCalendar::PendingChange.where(action: "remove", google_event_id: "abc123")).to exist
  end

  it "sends the event to Google when it was published while the save ran" do
    record = create(:event, space: space, created_by: admin, draft: true, **starts)

    saved = save_all_while(record, { draft: false }, times: ten, keep_series_times: "1")

    expect(saved).to have_attributes(title: "Renamed", draft: false)
    expect(GoogleCalendar::PendingChange.where(action: "push", event_id: record.id)).to exist
  end

  it "asks Google for nothing when the event was unpublished while the save ran" do
    record = create(:event, space: space, created_by: admin, draft: false, **starts)

    save_all_while(record, { draft: true, google_event_id: nil }, times: ten, keep_series_times: "1")

    expect(GoogleCalendar::PendingChange.where(event_id: record.id)).not_to exist
  end
end
