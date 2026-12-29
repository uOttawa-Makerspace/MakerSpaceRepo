# frozen_string_literal: true

require "rails_helper"

# A stored series whose rule cannot be read: an end that is no date, or a count with no value. None is made by the
# forms. A cut or a changed occurrence is refused and nothing changes, and the calendar feed draws it once.
RSpec.describe "A series with a rule that cannot be read",
  type: :request,
  mutant_expression: [
    "Admin::EventsController#delete_with_scope",
    "Staff::UnavailabilitiesController#delete_with_scope",
    "CalendarDialog#refuse_unreadable_series",
  ] do
  let(:space) { create(:space) }
  let(:admin) { create(:user, :admin) }
  let(:first) { Time.utc(2027, 4, 5, 14) }
  let(:opened) { "2027-04-19T14:00:00Z" }
  let(:refusal) { "Recurrence rule #{RecurrenceRuleValidator::UNPARSEABLE}" }

  before { post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" } }

  def weekly(part = nil) = ["DTSTART:20270405T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO", part].compact.join(";")

  def event_with(rule)
    times = { start_time: first, end_time: first + 1.hour, recurrence_rule: weekly }
    event = create(:event, space: space, created_by: admin, **times)
    event.update_column(:recurrence_rule, rule)
    event
  end

  def unavailability_with(rule)
    record = create(:staff_unavailability, user: admin, start_time: first, end_time: first + 1.hour,
                                           recurrence_rule: weekly)
    record.update_column(:recurrence_rule, rule)
    record
  end

  def change_this(path, key, record, fields = {})
    times = { utc_start_time: "2027-04-20T14:00:00Z", utc_end_time: "2027-04-20T15:00:00Z" }
    patch path, params: { update_scope: "this", start_date: opened, key => fields.merge(times) }
    expect(record.class.count).to eq(1)
  end

  ["UNTIL=20271399", "UNTIL=garbage", "COUNT="].each do |part|
    context "with #{part}" do
      let(:rule) { weekly(part) }

      it "keeps the event series when this event is deleted, with an alert" do
        event = event_with(rule)

        delete delete_with_scope_admin_event_path(event), params: { scope: "single", start_date: opened }

        expect(response).to have_http_status(:redirect)
        expect(flash[:alert]).to eq("#{I18n.t('failed_saves.event_update')} #{refusal}")
        expect(event.reload.recurrence_rule).to eq(rule)
      end

      it "keeps the unavailability series when this one is deleted, with an alert" do
        record = unavailability_with(rule)

        delete delete_with_scope_staff_unavailability_path(record), params: { scope: "single", start_date: opened }

        expect(response).to have_http_status(:redirect)
        expect(flash[:alert]).to eq("#{I18n.t('failed_saves.unavailability_update')} #{refusal}")
        expect(record.reload.recurrence_rule).to eq(rule)
      end

      it "writes a new end over it when this event and the following ones are deleted" do
        event = event_with(rule)

        delete delete_with_scope_admin_event_path(event), params: { scope: "following", start_date: opened }

        expect(flash[:notice]).to eq("This and following deleted.")
        expect(event.reload.recurrence_rule)
          .to eq("DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270419T035959Z")
      end

      it "refuses a change of this event, and changes nothing" do
        event = event_with(rule)

        change_this(admin_event_path(event), :event, event, event_type: "meeting", title: "Moved", space_id: space.id)

        expect(flash[:alert]).to eq("#{I18n.t('failed_saves.event_update')} #{refusal}")
        expect(event.reload.recurrence_rule).to eq(rule)
      end

      it "refuses a change of this unavailability, and changes nothing" do
        record = unavailability_with(rule)

        change_this(staff_unavailability_path(record), :staff_unavailability, record, title: "Moved")

        expect(flash[:alert]).to eq("#{I18n.t('failed_saves.unavailability_update')} #{refusal}")
        expect(record.reload.recurrence_rule).to eq(rule)
      end

      it "draws the series once, marked, beside the rest of the calendar" do
        event = event_with(rule)
        other = event_with(weekly)

        get json_admin_events_path(id: space.id), params: { start: "2027-04-05", end: "2027-04-20" }

        expect(response).to have_http_status(:ok)
        rows = response.parsed_body.flat_map { |group| group["events"] }
        marked = rows.select { |row| row.dig("extendedProps", "unreadableSeries") }
        expect(marked.map { |row| Time.iso8601(row["start"]) }).to eq([event.start_time])
        expect(rows.size - marked.size).to eq(3)
        expect(rows.map { |row| row["id"].to_s }.uniq).to contain_exactly("event-#{event.id}", "event-#{other.id}")
      end
    end
  end

  it "keeps a series that repeats more often than daily, and says so" do
    rule = "DTSTART:20270405T140000Z\nRRULE:FREQ=HOURLY"
    event = event_with(rule)
    record = unavailability_with(rule)
    message = "Recurrence rule #{RecurrenceRuleValidator::MESSAGE}"

    delete delete_with_scope_admin_event_path(event), params: { scope: "single", start_date: opened }
    expect(flash[:alert]).to eq("#{I18n.t('failed_saves.event_update')} #{message}")
    delete delete_with_scope_staff_unavailability_path(record), params: { scope: "single", start_date: opened }
    expect(flash[:alert]).to eq("#{I18n.t('failed_saves.unavailability_update')} #{message}")

    expect([event.reload.recurrence_rule, record.reload.recurrence_rule]).to eq([rule, rule])
  end

  # Readable, so the cut is written and then refused by the rule's validation, which does not allow BYSETPOS.
  it "keeps a series whose cut the validation refuses, with its message" do
    rule = weekly("BYSETPOS=1")
    event = event_with(rule)
    record = unavailability_with(rule)

    delete delete_with_scope_admin_event_path(event), params: { scope: "single", start_date: opened }
    expect(flash[:alert]).to start_with("#{I18n.t('failed_saves.event_update')} Recurrence rule")
    delete delete_with_scope_staff_unavailability_path(record), params: { scope: "single", start_date: opened }
    expect(flash[:alert]).to start_with("#{I18n.t('failed_saves.unavailability_update')} Recurrence rule")

    expect([event.reload.recurrence_rule, record.reload.recurrence_rule]).to eq([rule, rule])
  end
end
