# frozen_string_literal: true

require "rails_helper"

# A calendar dialog is a Turbo form: it asks for a Turbo Stream. A save gets the flash plus the signal that closes the
# dialog and fetches the calendar again; a refusal gets the alert inside the dialog, which stays open. Any other
# request is redirected as before.
RSpec.describe "Calendar dialog answers",
  type: :request,
  mutant_expression: [
    "Admin::EventsController*",
    "Admin::Events::PublicationsController*",
    "Admin::CalendarController*",
    "Staff::UnavailabilitiesController*",
    "CalendarDialog*",
    "ScheduleValidations*",
  ] do
  include SpacesSpecHelpers

  let(:space) { create(:space) }
  let(:admin) { create(:user, :admin, booking_approval: true) }
  let(:turbo) { { "Accept" => "text/vnd.turbo-stream.html, text/html, application/xhtml+xml" } }
  let(:from_calendar) { turbo.merge("HTTP_REFERER" => admin_calendar_index_url) }
  let(:event_params) do
    { event: { event_type: "meeting", title: "Meeting", space_id: space.id,
               utc_start_time: "2027-04-01 10:00", utc_end_time: "2027-04-01 11:00" } }
  end
  let(:series) do
    create(:event, space: space, created_by: admin, start_time: Time.utc(2027, 4, 5, 14), end_time: Time.utc(2027, 4, 5, 15),
                   recurrence_rule: "DTSTART:20270405T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4")
  end

  before do
    admin
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
  end

  def expect_stream(text)
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    expect(response.body).to include('<turbo-stream action="update" target="flash">').and include(text)
    expect(response.body).to include('data-controller="calendar-saved"')
  end

  # A refusal shows the alert inside the open dialog and leaves the dialog, the page flash and the calendar as they
  # are, so what was typed stays.
  def expect_refusal(text)
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    alert = Nokogiri::HTML5.fragment(response.body).at_css('turbo-stream[action="update"][target="calendar_dialog_alert"]')
    expect(alert.at_css("template .alert-danger").text).to include(text)
    expect(response.body).not_to include('target="flash"')
    expect(response.body).not_to include("calendar-saved")
  end

  describe "admin event dialog" do
    it "answers a create with the stream" do
      expect { post admin_events_path, params: event_params, headers: turbo }.to change(Event, :count).by(1)
      expect_stream("Event created successfully.")
    end

    it "does not show the flash again on the next page" do
      post admin_events_path, params: event_params, headers: turbo
      get admin_calendar_index_path
      expect(response.body).not_to include("Event created successfully.")
    end

    it "answers a refused create with the alert in the stream and saves nothing" do
      expect { post admin_events_path, params: event_params.deep_merge(event: { space_id: nil }), headers: turbo }
        .not_to change(Event, :count)
      expect_refusal("Failed to create event")
    end

    it "answers an update with the stream" do
      event = create(:event, space: space, title: "Old", created_by: admin)
      patch admin_event_path(event), params: event_params, headers: turbo
      expect_stream("Event updated successfully.")
      expect(event.reload.title).to eq("Meeting")
    end

    it "answers an update of one occurrence and of the series with the stream" do
      patch admin_event_path(series), params: event_params.merge(update_scope: "nonsense"), headers: turbo
      expect_refusal("Invalid update scope.")
      patch admin_event_path(series), params: event_params.merge(update_scope: "this"), headers: turbo
      expect_stream(I18n.t("admin_events.occurrence_now_draft"))
      patch admin_event_path(series), params: event_params.merge(update_scope: "all"), headers: turbo
      expect_stream("Event updated successfully.")
    end

    it "answers a request without usable times with the alert in the stream" do
      patch admin_event_path(series), params: { event: { title: "x", event_type: "meeting" } }, headers: turbo
      expect_refusal(I18n.t("admin_events.times_required"))
    end

    it "answers every delete scope with the stream" do
      delete delete_with_scope_admin_event_path(series), params: { scope: "single", start_date: "2027-04-12T14:00:00Z" }, headers: turbo
      expect_stream("This occurrence deleted.")
      delete delete_with_scope_admin_event_path(series), params: { scope: "following", start_date: "2027-04-19T14:00:00Z" }, headers: turbo
      expect_stream("This and following deleted.")
      delete delete_with_scope_admin_event_path(series), params: { scope: "single" }, headers: turbo
      expect_refusal(I18n.t("admin_events.start_date_required"))
      delete delete_with_scope_admin_event_path(series), params: { scope: "other" }, headers: turbo
      expect_refusal("Invalid delete scope: other")
      delete delete_with_scope_admin_event_path(series), params: { scope: "all" }, headers: turbo
      expect_stream("Event series deleted.")
      expect(Event.exists?(series.id)).to be(false)
    end

    it "answers the delete of a single event with the stream" do
      event = create(:event, space: space, created_by: admin)
      delete delete_with_scope_admin_event_path(event), params: { scope: "all" }, headers: turbo
      expect_stream("Event deleted.")
    end

    it "answers a refused update with the alert in the dialog and keeps the event" do
      event = create(:event, space: space, title: "Old", created_by: admin)
      weekly = event_params.deep_merge(event: { recurrence_rule: "DTSTART:20270401T100000Z\nRRULE:FREQ=WEEKLY" })
      patch admin_event_path(event), params: weekly, headers: turbo
      expect_refusal("Failed to update event")
      expect(event.reload.title).to eq("Old")
    end

    it "answers a refused publish with the alert in the dialog and keeps the draft" do
      event = create(:event, space: space, created_by: admin, draft: true, event_type: "training", training_id: nil)
      patch publish_admin_event_path(event), headers: turbo
      expect_refusal("Failed to publish event")
      expect(event.reload.draft).to be(true)
    end

    it "answers publish and unpublish with the stream" do
      event = create(:event, space: space, created_by: admin, draft: true)
      patch publish_admin_event_path(event), headers: turbo
      expect_stream("Event published successfully.")
      delete admin_event_publication_path(event), headers: turbo
      expect_stream("Event unpublished successfully.")
    end

    it "keeps the redirect for a request that does not ask for a stream" do
      post admin_events_path, params: event_params, headers: { "HTTP_REFERER" => admin_calendar_index_url }
      expect(response).to redirect_to(admin_calendar_index_url)
      expect(flash[:notice]).to eq("Event created successfully.")

      delete delete_with_scope_admin_event_path(series), params: { scope: "all" }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:notice]).to eq("Event series deleted.")
    end

    it "refuses a delete of a series whose stored rule no longer validates, and keeps the rule" do
      hourly = "DTSTART:20270405T140000Z\nRRULE:FREQ=HOURLY;COUNT=3"
      series.update_column(:recurrence_rule, hourly)
      delete delete_with_scope_admin_event_path(series), params: { scope: "single", start_date: "2027-04-05T14:00:00Z" }, headers: turbo
      expect_refusal("Failed to update event")
      expect(series.reload.recurrence_rule).to eq(hourly)
    end

    it "redirects an invalid delete scope with the alert" do
      delete delete_with_scope_admin_event_path(series), params: { scope: "other" }, headers: from_calendar.except("Accept")
      expect(response).to redirect_to(admin_calendar_index_url)
      expect(flash[:alert]).to eq("Invalid delete scope: other")
    end

    it "keeps the bulk publish as a redirect" do
      patch publish_admin_events_path, params: { space_id: space.id, view_start_date: "2027-04-01", view_end_date: "2027-04-30" },
                                       headers: from_calendar
      expect(response).to redirect_to(admin_calendar_index_url)
    end
  end

  describe "where a request that did not ask for a stream goes next" do
    it "goes back to the page it came from" do
      expect do
        post admin_events_path, params: event_params, headers: { "HTTP_REFERER" => staff_unavailabilities_url }
      end.to change(Event, :count).by(1)
      expect(response).to redirect_to(staff_unavailabilities_url)
    end

    it "goes to the admin calendar when it came from another site or from nowhere" do
      expect do
        post admin_events_path, params: event_params, headers: { "HTTP_REFERER" => "https://other.example/page" }
      end.to change(Event, :count).by(1)
      expect(response).to redirect_to(admin_calendar_index_path)
      expect { post admin_events_path, params: event_params }.to change(Event, :count).by(1)
      expect(response).to redirect_to(admin_calendar_index_path)
    end
  end

  describe "what a stream shows" do
    it "shows only the notice after a save, never an empty alert" do
      post admin_events_path, params: event_params, headers: turbo
      page = Nokogiri::HTML5.fragment(response.body)
      expect(page.css(".alert-success").map(&:text).join).to include("Event created successfully.")
      expect(page.css(".alert-danger")).to be_empty
    end

    it "shows only the alert after a refusal, never an empty notice" do
      post admin_events_path, params: event_params.deep_merge(event: { space_id: nil }), headers: turbo
      page = Nokogiri::HTML5.fragment(response.body)
      expect(page.css(".alert-danger").map(&:text).join).to include("Failed to create event")
      expect(page.css(".alert-success")).to be_empty
    end
  end

  describe "cutting a series that was stored without a start line" do
    it "starts the cut series where the event starts" do
      bare = create(:event, space: space, created_by: admin, start_time: Time.utc(2027, 4, 5, 14),
                            end_time: Time.utc(2027, 4, 5, 15),
                            recurrence_rule: "RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4")
      delete delete_with_scope_admin_event_path(bare),
             params: { scope: "following", start_date: "2027-04-19T14:00:00Z" }, headers: turbo
      expect_stream("This and following deleted.")
      expect(bare.reload.recurrence_rule).to include("DTSTART;TZID=America/Toronto:20270405T100000")
                                               .and include("UNTIL=20270419T035959Z")
    end

    it "reads the occurrence's start in any zone offset" do
      delete delete_with_scope_admin_event_path(series),
             params: { scope: "following", start_date: "2027-04-19T10:00:00-04:00" }, headers: turbo
      expect(series.reload.recurrence_rule).to include("UNTIL=20270419T035959Z")
    end
  end

  describe "deleting a day from a page that still shows it" do
    let(:changed) { I18n.t("calendar_dialog.entry_changed") }
    let(:unavailability) do
      create(:staff_unavailability, user: admin, start_time: series.start_time, end_time: series.end_time,
                                    recurrence_rule: series.recurrence_rule)
    end

    { "single" => "the day was deleted already", "following" => "the series was ended before it" }.each do |scope, what|
      it "refuses #{scope} on both calendars when #{what}, and writes nothing" do
        [[series, delete_with_scope_admin_event_path(series)],
         [unavailability, delete_with_scope_staff_unavailability_path(unavailability)]].each do |record, path|
          cut = { "single" => "\nEXDATE:20270419T140000Z", "following" => "" }.fetch(scope)
          shortened = record.recurrence_rule.sub("COUNT=4", "COUNT=2")
          rule = scope == "single" ? "#{record.recurrence_rule}#{cut}" : shortened
          record.update_columns(recurrence_rule: rule)

          delete path, params: { scope: scope, start_date: "2027-04-19T14:00:00Z" }, headers: turbo

          expect_refusal(changed)
          expect(record.reload.recurrence_rule).to eq(rule)
        end
      end
    end
  end

  describe "deleting a day of an entry that does not repeat (any more)",
           mutant_expression: %w[Admin::EventsController* Admin::EventsController#delete_with_scope
                                 Admin::EventsController#remove_event Staff::UnavailabilitiesController*
                                 CalendarDialog*] do
    let(:changed) { I18n.t("calendar_dialog.entry_changed") }
    # Monday 5 April 2027, 10:00 Toronto time. A page still showing its old series offers 19 April.
    let(:times) { { start_time: Time.utc(2027, 4, 5, 14), end_time: Time.utc(2027, 4, 5, 15) } }
    let(:event) { create(:event, space: space, created_by: admin, **times) }
    let(:unavailability) { create(:staff_unavailability, user: admin, **times) }
    let(:own_day) { "2027-04-05T14:00:00Z" }

    # [record, its delete path, the answer of a delete there]
    def singles
      [[event, delete_with_scope_admin_event_path(event), "Event deleted."],
       [unavailability, delete_with_scope_staff_unavailability_path(unavailability), "Unavailability deleted."]]
    end

    def delete_day(path, scope, start_date)
      delete path, params: { scope: scope, start_date: start_date }, headers: turbo
    end

    def expect_kept(record)
      expect_refusal(changed)
      expect(record.class.exists?(record.id)).to be(true)
    end

    %w[single following].each do |scope|
      it "refuses #{scope} for a day it does not have, on both calendars" do
        singles.each do |record, path, _answer|
          delete_day(path, scope, "2027-04-19T14:00:00Z")
          expect_kept(record)
        end
      end
    end

    it "refuses a delete from a dialog opened before it was moved" do
      singles.each do |record, path, _answer|
        record.update!(start_time: record.start_time + 1.hour, end_time: record.end_time + 1.hour)
        delete_day(path, "single", own_day)
        expect_kept(record)
      end
    end

    it "deletes it from a dialog opened on it, and for All events whatever day is named" do
      { "single" => own_day, "all" => "2027-04-19T14:00:00Z" }.each do |scope, day|
        entries = [create(:event, space: space, created_by: admin, **times),
                   create(:staff_unavailability, user: admin, **times)]
        delete_day(delete_with_scope_admin_event_path(entries.first), scope, day)
        expect_stream("Event deleted.")
        delete_day(delete_with_scope_staff_unavailability_path(entries.last), scope, day)
        expect_stream("Unavailability deleted.")
        expect(entries.map { |entry| entry.class.exists?(entry.id) }).to eq([false, false])
      end
    end

    it "deletes an all-day entry from a dialog opened on it" do
      day = create(:event, space: space, created_by: admin, start_time: Time.utc(2027, 4, 5, 4),
                           end_time: Time.utc(2027, 4, 6, 4))

      delete_day(delete_with_scope_admin_event_path(day), "single", "2027-04-05T04:00:00Z")

      expect_stream("Event deleted.")
    end

    it "refuses a day that is no time, and deletes nothing" do
      singles.each do |record, path, _answer|
        delete_day(path, "single", "someday")
        expect_refusal(I18n.t("admin_events.start_date_required"))
        expect(record.class.exists?(record.id)).to be(true)
      end
    end

    it "does not delete a series that the entry was made while the request ran" do
      [[event, Event], [unavailability, StaffUnavailability]].each do |record, model|
        stale = model.find(record.id)
        record.update!(recurrence_rule: "DTSTART:20270405T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4")
        allow(model).to receive(:find).and_return(stale)
      end

      singles.each do |record, path, _answer|
        delete_day(path, "single", own_day)
        expect_kept(record)
      end
    end

    it "does not cut a series that was made a single entry while the request ran" do
      rule = "DTSTART:20270405T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4"

      %w[single following].product(singles).each do |scope, (record, path, _answer)|
        record.update!(recurrence_rule: rule)
        stale = record.class.find(record.id)
        record.update!(recurrence_rule: nil)
        allow(record.class).to receive(:find).and_return(stale)

        delete_day(path, scope, own_day)

        expect_kept(record)
        allow(record.class).to receive(:find).and_call_original
      end
    end
  end

  describe "a cut that leaves the series no day" do
    let(:unavailability) do
      create(:staff_unavailability, user: admin, start_time: series.start_time, end_time: series.end_time,
                                    recurrence_rule: series.recurrence_rule)
    end
    let(:day) { { "first" => "2027-04-05T14:00:00Z", "last" => "2027-04-12T14:00:00Z" } }

    # [record, its delete path, the answer of "All events" there]
    def both
      [[series, delete_with_scope_admin_event_path(series), "Event series deleted."],
       [unavailability, delete_with_scope_staff_unavailability_path(unavailability), "All occurrences deleted."]]
    end

    it "deletes the whole series for this and following on the first day, with the answer of All events" do
      both.each do |record, path, answer|
        delete path, params: { scope: "following", start_date: day["first"] }, headers: turbo

        expect_stream(answer)
        expect(record.class.exists?(record.id)).to be(false)
      end
    end

    it "deletes the whole series with its last day, deleted one by one" do
      both.each do |record, path, answer|
        record.update!(recurrence_rule: record.recurrence_rule.sub("COUNT=4", "COUNT=2"))
        delete path, params: { scope: "single", start_date: day["first"] }, headers: turbo
        expect(record.class.exists?(record.id)).to be(true)

        delete path, params: { scope: "single", start_date: day["last"] }, headers: turbo

        expect_stream(answer)
        expect(record.class.exists?(record.id)).to be(false)
      end
    end

    it "removes the Google copy of a published series it deletes" do
      series.update_columns(google_event_id: "copy-1", google_calendar_id: "staff@example.com")

      expect do
        delete delete_with_scope_admin_event_path(series), params: { scope: "following", start_date: day["first"] },
                                                           headers: turbo
      end.to change { GoogleCalendar::PendingChange.where(google_event_id: "copy-1").count }.by(1)
    end

    it "removes it from the calendar of its space when the series records none" do
      series.update_columns(google_event_id: "copy-2")

      delete delete_with_scope_admin_event_path(series), params: { scope: "following", start_date: day["first"] },
                                                         headers: turbo

      expect(GoogleCalendar::PendingChange.where(google_event_id: "copy-2").sole.calendar_id)
        .to eq(GoogleCalendar::EventPublisher.calendar_id_for(space))
    end

    it "keeps the one-off, with its people, and removes the series when the only day left is changed" do
      create(:event_assignment, event: series, user: admin)
      series.update!(recurrence_rule: series.recurrence_rule.sub("COUNT=4", "COUNT=1"))
      series.update_columns(google_event_id: "copy-3", google_calendar_id: "staff@example.com")
      posted = event_params.merge(update_scope: "this", start_date: day["first"],
                                  shown_staff: ["", admin.id], staff_select: [admin.id])

      patch admin_event_path(series), params: posted, headers: turbo

      expect(GoogleCalendar::PendingChange.where(event_id: series.id).pluck(:action, :google_event_id))
        .to eq([%w[remove copy-3]])
      expect(GoogleCalendar::PendingChange.where(action: "push")).to be_empty

      expect_stream(I18n.t("admin_events.occurrence_now_draft"))
      expect(Event.exists?(series.id)).to be(false)
      expect(Event.sole).to have_attributes(recurrence_rule: nil, start_time: Time.utc(2027, 4, 1, 10))
      expect(Event.sole.users).to eq([admin])
    end

    it "keeps the one-off unavailability and removes the series when the only day left is changed" do
      unavailability.update!(recurrence_rule: unavailability.recurrence_rule.sub("COUNT=4", "COUNT=1"))
      one_off = { title: "Once", utc_start_time: "2027-04-06T14:00:00Z", utc_end_time: "2027-04-06T15:00:00Z" }

      patch staff_unavailability_path(unavailability), headers: turbo,
            params: { staff_unavailability: one_off, update_scope: "this", start_date: day["first"] }

      expect_stream("This occurrence updated successfully.")
      expect(StaffUnavailability.sole).to have_attributes(title: "Once", recurrence_rule: nil, user_id: admin.id)
    end
  end

  describe "changing one day of a series" do
    let(:now_a_draft) do
      "This day was changed and is now a draft: staff, the public calendar and Google do not show it " \
      "until it is published."
    end

    def change_one_day(**options)
      patch admin_event_path(series, **options),
            params: event_params.merge(update_scope: "this", start_date: "2027-04-12T14:00:00Z"), headers: turbo
    end

    it "says the day is a draft now when the series is published" do
      change_one_day

      expect_stream(now_a_draft)
      expect(response.body).to include('data-calendar-saved-reveal-value="true"')
      expect(Event.where.not(id: series.id).sole.draft).to be(true)
      expect(series.reload.draft).to be(false)
    end

    it "says it in French on a French page" do
      change_one_day(locale: "fr")

      expect_stream("Ce jour a été modifié et est maintenant un brouillon")
    end

    it "keeps the usual words for a draft series" do
      series.update!(draft: true)

      change_one_day

      expect_stream("This event occurrence updated successfully.")
      expect(response.body).not_to include("is now a draft")
      expect(response.body).not_to include("calendar-saved-reveal")
    end
  end

  describe "Update all events from a page opened before the series was cut" do
    let(:rule) { "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO" }
    let(:cut) { "#{rule};UNTIL=20270420T035959Z\nEXDATE:20270412T140000Z" }
    let(:ten) { { utc_start_time: "2027-04-05T14:00:00Z", utc_end_time: "2027-04-05T15:00:00Z" } }
    let(:unavailability) do
      create(:staff_unavailability, user: admin, start_time: series.start_time, end_time: series.end_time,
                                    recurrence_rule: rule)
    end

    def save_all(record, **params)
      sent = { title: "Renamed", recurrence_rule: rule, **ten, **params.delete(:fields).to_h }
      if record.is_a?(Event)
        posted = { event: event_params[:event].merge(sent), update_scope: "all", **params }
        patch admin_event_path(record), params: posted, headers: turbo
      else
        posted = { staff_unavailability: sent, update_scope: "all", **params }
        patch staff_unavailability_path(record), params: posted, headers: turbo
      end
      record.reload
    end

    def both
      series.update!(recurrence_rule: rule)
      [series, unavailability].each { |record| record.update_columns(recurrence_rule: cut) }
    end

    it "keeps the stored repeat when the dialog left it alone" do
      both.each do |record|
        saved = save_all(record, keep_series_times: "1", keep_series_repeat: "1")

        expect(saved).to have_attributes(title: "Renamed", recurrence_rule: cut)
      end
    end

    it "moves the stored repeat, its end at the end of that day, to a new clock time" do
      both.each do |record|
        record.update_columns(recurrence_rule: cut.sub("20270420T035959Z", "20270419T140000Z"))

        an_hour_later = { utc_start_time: "2027-04-05T15:00:00Z", utc_end_time: "2027-04-05T16:00:00Z" }

        saved = save_all(record, fields: an_hour_later, keep_series_repeat: "1")

        expect(saved.recurrence_rule).to eq("DTSTART;TZID=America/Toronto:20270405T110000\n" \
                                            "RRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270420T035959Z\n" \
                                            "EXDATE:20270412T150000Z")
      end
    end

    it "takes the posted repeat when the person changed it" do
      both.each do |record|
        posted = "#{rule};UNTIL=20270503T035959Z"

        saved = save_all(record, fields: { recurrence_rule: posted }, keep_series_times: "1")

        expect(saved.recurrence_rule).to eq(posted)
      end
    end

  end

  describe "saving from a page that still shows a series, after the entry was made a single one" do
    let(:changed) { I18n.t("calendar_dialog.entry_changed") }
    # Monday 5 April 2027, 10:00 Toronto time. The page still holds the weekly series and offers 19 April.
    let(:rule) { "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO" }
    let(:times) { { start_time: Time.utc(2027, 4, 5, 14), end_time: Time.utc(2027, 4, 5, 15) } }
    let(:event) { create(:event, space: space, created_by: admin, title: "Kept", **times) }
    let(:unavailability) { create(:staff_unavailability, user: admin, title: "Kept", **times) }
    let(:own_day) { "2027-04-05T14:00:00Z" }
    let(:later_day) { "2027-04-19T14:00:00Z" }

    def later(hour)
      { utc_start_time: "2027-04-19T#{hour}:00:00Z", utc_end_time: "2027-04-19T#{hour + 1}:00:00Z" }
    end

    def save(record, fields: {}, **params)
      sent = { title: "Renamed", recurrence_rule: rule, **later(14), **fields }
      if record.is_a?(Event)
        patch admin_event_path(record), params: { event: event_params[:event].merge(sent), **params }, headers: turbo
      else
        patch staff_unavailability_path(record), params: { staff_unavailability: sent, **params }, headers: turbo
      end
    end

    def stored(record) = record.class.find(record.id)

    def as_left_alone = { keep_series_times: "1", keep_series_repeat: "1" }

    it "leaves it a single entry on its own day for All events" do
      [event, unavailability].each do |record|
        save(record, update_scope: "all", start_date: later_day, **as_left_alone)

        expect(stored(record)).to have_attributes(title: "Renamed", recurrence_rule: nil, **times)
      end
    end

    it "moves it to a new clock time on its own day for All events" do
      [event, unavailability].each do |record|
        save(record, fields: later(15), update_scope: "all", start_date: later_day, keep_series_repeat: "1")

        expect(stored(record)).to have_attributes(recurrence_rule: nil, start_time: Time.utc(2027, 4, 5, 15),
                                                  end_time: Time.utc(2027, 4, 5, 16))
      end
    end

    it "refuses This event only for a day it does not have, and writes nothing" do
      [event, unavailability].each do |record|
        save(record, update_scope: "this", start_date: later_day, **as_left_alone)

        expect_refusal(changed)
        expect(stored(record)).to have_attributes(title: "Kept", recurrence_rule: nil, **times)
      end
      expect([Event.count, StaffUnavailability.count]).to eq([1, 1])
    end

    it "refuses All events with a repeat to store, which would make it a series again" do
      [event, unavailability].each do |record|
        save(record, update_scope: "all", start_date: later_day, keep_series_times: "1")

        expect_refusal(changed)
        expect(stored(record)).to have_attributes(title: "Kept", recurrence_rule: nil, **times)
      end
    end

    # Such a page sends no opened day and no marks: a change of the title alone posts the repeat too.
    it "refuses All events from a page opened before the release" do
      [event, unavailability].each do |record|
        save(record, update_scope: "all")

        expect_refusal(changed)
        expect(stored(record)).to have_attributes(title: "Kept", recurrence_rule: nil, **times)
      end
    end

    it "refuses changed times for All events when it was moved to another clock time" do
      [event, unavailability].each do |record|
        record.update!(start_time: record.start_time + 4.hours, end_time: record.end_time + 4.hours)

        save(record, fields: later(15), update_scope: "all", start_date: later_day, keep_series_repeat: "1")

        expect_refusal(changed)
        expect(stored(record)).to have_attributes(title: "Kept", start_time: Time.utc(2027, 4, 5, 18))
      end
    end

    it "does not bring the repeat back when This event only names the day it has" do
      [event, unavailability].each do |record|
        save(record, fields: { utc_start_time: own_day }, update_scope: "this", start_date: own_day, **as_left_alone)

        expect(stored(record)).to have_attributes(title: "Renamed", recurrence_rule: nil, **times)
      end
    end

    # A dialog opened on a single entry posts no scope, its own start and no marks.
    it "saves from a dialog opened on the single entry, which may make it repeat" do
      [event, unavailability].each do |record|
        save(record, fields: { utc_start_time: own_day, utc_end_time: "2027-04-05T15:00:00Z" }, start_date: own_day)

        expect(stored(record)).to have_attributes(title: "Renamed", recurrence_rule: rule)
      end
    end

    { "Event" => :event, "StaffUnavailability" => :unavailability }.each do |name, entry|
      it "does not make the #{name} repeat again when This event only comes with a changed repeat" do
        record = send(entry)

        save(record, fields: { utc_start_time: own_day, utc_end_time: "2027-04-05T15:00:00Z" },
                     update_scope: "this", start_date: own_day)

        expect_refusal(changed)
        expect(stored(record)).to have_attributes(title: "Kept", recurrence_rule: nil, **times)
      end
    end

    it "saves an all-day entry from a dialog opened on it" do
      day = { start_time: Time.utc(2027, 4, 5, 4), end_time: Time.utc(2027, 4, 6, 4) }
      event.update!(day)
      unavailability.update!(day)
      sent = { utc_start_time: "2027-04-05T04:00:00Z", utc_end_time: "2027-04-06T04:00:00Z", recurrence_rule: "" }

      [event, unavailability].each do |record|
        save(record, fields: sent, update_scope: "this", start_date: "2027-04-05T04:00:00Z")

        expect(stored(record)).to have_attributes(title: "Renamed", **day)
      end
    end

    it "refuses a save from a dialog opened before the entry was moved" do
      [event, unavailability].each do |record|
        record.update!(start_time: record.start_time + 1.hour, end_time: record.end_time + 1.hour)

        save(record, update_scope: "this", start_date: own_day, keep_series_times: "1")

        expect_refusal(changed)
        expect(stored(record).title).to eq("Kept")
      end
    end

    it "asks under the row lock whether the entry is still on the day opened" do
      [event, unavailability].each do |record|
        stale = stored(record)
        record.update!(start_time: record.start_time + 1.hour, end_time: record.end_time + 1.hour)
        allow(record.class).to receive(:find).and_return(stale)

        save(record, update_scope: "this", start_date: own_day, keep_series_times: "1")

        expect_refusal(changed)
        allow(record.class).to receive(:find).and_call_original
        expect(stored(record).title).to eq("Kept")
      end
    end

    it "does not split a series that was made a single entry while the request ran" do
      [event, unavailability].each do |record|
        record.update!(recurrence_rule: rule)
        stale = stored(record)
        record.update!(recurrence_rule: nil)
        allow(record.class).to receive(:find).and_return(stale)

        save(record, fields: { utc_start_time: own_day }, update_scope: "this", start_date: own_day)

        expect_refusal(changed)
        allow(record.class).to receive(:find).and_call_original
        expect(stored(record)).to have_attributes(title: "Kept", recurrence_rule: nil)
      end
      expect([Event.count, StaffUnavailability.count]).to eq([1, 1])
    end

    it "refuses a day that is no time" do
      [event, unavailability].each do |record|
        save(record, update_scope: "this", start_date: "someday")

        expect_refusal(I18n.t("admin_events.start_date_required"))
        expect(stored(record).title).to eq("Kept")
      end
    end
  end

  describe "Update all events from a page that names a day that is no time" do
    it "is refused though the times were left alone, on both calendars" do
      posted = { update_scope: "all", start_date: "someday", keep_series_times: "1" }
      stored = series.slice(:start_time, :end_time, :recurrence_rule)
      unavailability = create(:staff_unavailability, user: admin, **stored)

      sent = { title: "Renamed", utc_start_time: "2027-04-05T14:00:00Z", utc_end_time: "2027-04-05T15:00:00Z" }

      { admin_event_path(series) => event_params,
        staff_unavailability_path(unavailability) => { staff_unavailability: sent } }.each do |path, fields|
        patch path, params: { **fields, **posted }, headers: turbo

        expect_refusal(I18n.t("admin_events.start_date_required"))
      end
      expect(StaffUnavailability.find(unavailability.id).title).to eq(unavailability.title)
    end
  end

  describe "Update all events with changed times, after the series was moved" do
    # Mondays from 5 April 2027: 10:00 to 11:00 Toronto time when the dialog was opened, then 14:00 to 15:00.
    let(:rule) { "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO" }
    let(:opened) { "2027-04-12T14:00:00Z" }
    let(:moved) do
      { start_time: Time.utc(2027, 4, 5, 18), end_time: Time.utc(2027, 4, 5, 19),
        recurrence_rule: rule.sub("T100000", "T140000") }
    end
    # Only the end was changed, to noon.
    let(:to_noon) { { utc_start_time: "2027-04-12T14:00:00Z", utc_end_time: "2027-04-12T16:00:00Z" } }
    let(:records) do
      series.update!(recurrence_rule: rule)
      stored = series.slice(:start_time, :end_time, :recurrence_rule).symbolize_keys
      [series, create(:staff_unavailability, user: admin, **stored)]
    end

    def save_all(record, **params)
      sent = { title: "Renamed", recurrence_rule: rule, **to_noon }
      posted = { update_scope: "all", start_date: opened, keep_series_repeat: "1", **params }
      if record.is_a?(Event)
        patch admin_event_path(record), params: { event: event_params[:event].merge(sent), **posted }, headers: turbo
      else
        patch staff_unavailability_path(record), params: { staff_unavailability: sent, **posted }, headers: turbo
      end
      record.class.find(record.id)
    end

    it "refuses it and keeps what was stored" do
      records.each do |record|
        record.update!(moved)

        saved = save_all(record)

        expect_refusal(I18n.t("calendar_dialog.entry_changed"))
        expect(saved).to have_attributes(title: record.title, **moved)
      end
    end

    it "saves it while the series still has the day opened at that time" do
      records.each do |record|
        expect(save_all(record)).to have_attributes(title: "Renamed", start_time: Time.utc(2027, 4, 5, 14),
                                                    end_time: Time.utc(2027, 4, 5, 16))
      end
    end

    it "saves it, keeping the stored times, when the times were left alone" do
      records.each do |record|
        record.update!(moved)

        expect(save_all(record, keep_series_times: "1")).to have_attributes(title: "Renamed", **moved)
      end
    end

    it "refuses a day that is no time" do
      records.each do |record|
        saved = save_all(record, start_date: "someday")

        expect_refusal(I18n.t("admin_events.start_date_required"))
        expect(saved.title).to eq(record.title)
      end
    end
  end

  # The dialog of a single entry posts no scope. A page opened before that was so still posts "this".
  describe "saving from a dialog of a single entry that is a series now" do
    let(:times) { { start_time: Time.utc(2027, 4, 5, 14), end_time: Time.utc(2027, 4, 5, 15) } }
    let(:rule) { "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO" }
    let(:sent) do
      { title: "Renamed", recurrence_rule: "", utc_start_time: "2027-04-05T14:00:00Z",
        utc_end_time: "2027-04-05T15:00:00Z" }
    end

    it "refuses it and leaves the series as it is, on both calendars" do
      event = create(:event, space: space, created_by: admin, title: "Kept", draft: false, **times)
      unavailability = create(:staff_unavailability, user: admin, title: "Kept", **times)

      { event => [admin_event_path(event), { event: event_params[:event].merge(sent) }],
        unavailability => [staff_unavailability_path(unavailability), { staff_unavailability: sent }] }
        .each do |record, (path, params)|
          record.update!(recurrence_rule: rule)

          patch path, params: { **params, start_date: "2027-04-05T14:00:00Z", keep_series_times: "1" }, headers: turbo

          expect_refusal(I18n.t("calendar_dialog.entry_changed"))
          expect(record.class.find(record.id)).to have_attributes(title: "Kept", recurrence_rule: rule)
        end
      expect([Event.count, StaffUnavailability.count]).to eq([1, 1])
    end
  end

  describe "a repeat that ends before it starts" do
    let(:message) { 'The repeat has no day between its start and its "Ends" date.' }

    # A repeat from Thursday 1 April 2027, 10:00 UTC.
    def repeat(until_date, weekday: nil)
      frequency = weekday ? "WEEKLY;BYDAY=#{weekday}" : "DAILY"
      "DTSTART:20270401T100000Z\nRRULE:FREQ=#{frequency};UNTIL=#{until_date}T235959Z"
    end

    def unavailability_params(rule)
      { staff_unavailability: { title: "Class", utc_start_time: "2027-04-01 10:00", utc_end_time: "2027-04-01 11:00",
                                recurrence_rule: rule } }
    end

    { "that ends the day before it starts" => ["20270331", nil],
      "whose only weekday comes after its end" => ["20270402", "MO"] }.each do |what, (until_date, weekday)|
      it "refuses a new one #{what}, on both calendars" do
        rule = repeat(until_date, weekday: weekday)

        posted = event_params.deep_merge(event: { recurrence_rule: rule })
        expect { post admin_events_path, params: posted, headers: turbo }.not_to change(Event, :count)
        expect_refusal(message)
        expect { post staff_unavailabilities_path, params: unavailability_params(rule), headers: turbo }
          .not_to change(StaffUnavailability, :count)
        expect_refusal(message)
      end
    end

    it "saves one that ends on the day it starts" do
      posted = event_params.deep_merge(event: { recurrence_rule: repeat("20270401") })

      post admin_events_path, params: posted, headers: turbo

      expect_stream("Event created successfully.")
    end

    it "refuses it when a single entry is made to repeat" do
      event = create(:event, space: space, created_by: admin)
      unavailability = create(:staff_unavailability, user: admin)

      patch admin_event_path(event), params: event_params.deep_merge(event: { recurrence_rule: repeat("20270331") }),
                                     headers: turbo
      expect_refusal(message)
      patch staff_unavailability_path(unavailability), params: unavailability_params(repeat("20270331")), headers: turbo
      expect_refusal(message)

      expect([event.reload.recurrence_rule, unavailability.reload.recurrence_rule]).to all(be_blank)
    end

    it "refuses an end set before the first day of a series by Update all events, and keeps the repeat" do
      same_days = series.slice(:start_time, :end_time, :recurrence_rule).symbolize_keys
      unavailability = create(:staff_unavailability, user: admin, **same_days)
      posted = "DTSTART:20270405T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270402T235959Z"
      times = { utc_start_time: "2027-04-12T14:00:00Z", utc_end_time: "2027-04-12T15:00:00Z", recurrence_rule: posted }

      saves = { series => [admin_event_path(series), { event: event_params[:event].merge(times) }],
                unavailability => [staff_unavailability_path(unavailability), { staff_unavailability: times }] }
      saves.each do |record, (path, sent)|
        stored = record.recurrence_rule
        patch path, params: sent.merge(update_scope: "all"), headers: turbo

        expect_refusal(message)
        expect(record.reload.recurrence_rule).to eq(stored)
      end
    end

    it "says so in French" do
      posted = event_params.deep_merge(event: { recurrence_rule: repeat("20270331") })

      post admin_events_path(locale: "fr"), params: posted, headers: turbo

      expect_refusal("La répétition ne contient aucun jour entre son début et sa date de fin.")
    end
  end

  describe "cutting a series that changed after the request read it" do
    it "works from the stored rule, so the later cut is not written over it, and records the editor" do
      stale = Event.find(series.id)
      cut_elsewhere = "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270419T035959Z"
      series.update!(recurrence_rule: cut_elsewhere)
      stored = series.recurrence_rule
      allow(Event).to receive(:find).and_return(stale)

      delete delete_with_scope_admin_event_path(series),
             params: { scope: "following", start_date: "2027-04-12T14:00:00Z" }, headers: turbo

      expect_stream("This and following deleted.")
      rule, editor = Event.where(id: series.id).pick(:recurrence_rule, :updated_by_id)
      expect(rule).to include("UNTIL=20270412T035959Z")
      expect(rule).not_to eq(stored)
      expect(editor).to eq(admin.id)

      delete delete_with_scope_admin_event_path(series),
             params: { scope: "following", start_date: "2027-04-26T14:00:00Z" }, headers: turbo

      expect_refusal(I18n.t("calendar_dialog.entry_changed"))
      expect(Event.where(id: series.id).pick(:recurrence_rule)).to eq(rule)
    end
  end

  describe "saving an event that another save changed after the request read it" do
    def change_meanwhile(event, **attributes)
      stale = Event.find(event.id)
      event.update!(attributes)
      allow(Event).to receive(:find).and_return(stale)
    end

    def save(event, **params)
      patch admin_event_path(event), params: event_params.deep_merge(keep_series_times: "1", **params), headers: turbo
      expect_stream("Event updated successfully.")
      Event.uncached { Event.where(id: event.id).sole }
    end

    it "does not write times the dialog left alone over the new ones" do
      event = create(:event, space: space, start_time: Time.utc(2027, 4, 1, 14), end_time: Time.utc(2027, 4, 1, 15))
      moved = { start_time: Time.utc(2027, 4, 1, 16), end_time: Time.utc(2027, 4, 1, 17) }
      change_meanwhile(event, **moved)

      expect(save(event, event: { description: "New words" })).to have_attributes(description: "New words", **moved)
    end

    it "does not bring back a day taken out of the series" do
      rule = "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4"
      series.update!(recurrence_rule: rule)
      change_meanwhile(series, recurrence_rule: "#{rule}\nEXDATE:20270412T140000Z")

      expect(save(series, update_scope: "all", event: { recurrence_rule: rule }).recurrence_rule)
        .to eq("#{rule}\nEXDATE:20270412T140000Z")
    end
  end

  describe "an entry that was deleted while its dialog was open" do
    let(:unavailability) { create(:staff_unavailability, user: admin) }
    let(:unavailability_params) do
      times = { utc_start_time: "2027-04-01T14:00:00Z", utc_end_time: "2027-04-01T15:00:00Z" }
      { staff_unavailability: { title: "Away", **times } }
    end

    def requests_for(event, unavailability)
      event_requests(event).merge(unavailability_requests(unavailability))
    end

    def event_requests(event)
      { "event save" => -> { patch admin_event_path(event), params: event_params, headers: turbo },
        "event delete" => lambda do
          delete delete_with_scope_admin_event_path(event), params: { scope: "all" }, headers: turbo
        end,
        "publish" => -> { patch publish_admin_events_path(id: event), headers: turbo },
        "unpublish" => -> { delete admin_event_publication_path(event), headers: turbo } }
    end

    def unavailability_requests(unavailability)
      { "save" => lambda do
          patch staff_unavailability_path(unavailability), params: unavailability_params, headers: turbo
        end,
        "delete" => -> { delete staff_unavailability_path(unavailability), headers: turbo },
        "scoped delete" => lambda do
          delete delete_with_scope_staff_unavailability_path(unavailability), params: { scope: "all" }, headers: turbo
        end }.transform_keys { |name| "unavailability #{name}" }
    end

    %w[en fr].each do |locale|
      it "refuses every save and delete inside the dialog, in #{locale}" do
        admin.update!(locale: locale)
        event = create(:event, space: space, created_by: admin, draft: true)
        requests = requests_for(event, unavailability)
        event.destroy!
        unavailability.destroy!

        requests.each_value do |request|
          request.call
          expect_refusal(I18n.t("calendar_dialog.entry_gone", locale: locale))
        end
      end
    end

    it "still answers a page request with the 404" do
      event = create(:event, space: space, created_by: admin)
      event.destroy!

      patch admin_event_path(event), params: event_params
      expect(response).to have_http_status(:not_found)
    end

    %w[en fr].each do |locale|
      it "says inside the dialog that the person is gone, for an account deleted meanwhile, in #{locale}" do
        admin.update!(locale: locale)
        person = create(:user, :staff)
        person.soft_delete!
        posted = unavailability_params.deep_merge(staff_unavailability: { user_id: person.id })

        expect { post staff_unavailabilities_path, params: posted, headers: turbo }
          .not_to change(StaffUnavailability, :count)

        expect_refusal(I18n.t("calendar_dialog.person_gone", locale: locale))
      end
    end

    it "answers staff about somebody else's entry exactly as about a missing one, and changes nothing" do
      others = unavailability
      stored = StaffUnavailability.find(others.id).attributes
      post login_authentication_path, params: { username_email: create(:user, :staff).username, password: "asa32A353#" }
      missing = StaffUnavailability.maximum(:id).to_i + others.id

      answers = [others.id, missing].map do |id|
        unavailability_requests(id).values.map do |request|
          request.call
          expect_refusal(I18n.t("calendar_dialog.entry_gone"))
          [response.status, response.body]
        end
      end

      expect(answers.first).to eq(answers.last)
      expect(StaffUnavailability.find(others.id).attributes).to eq(stored)
    end
  end

  describe "unavailability dialog" do
    let(:attrs) do
      { staff_unavailability: { title: "Class", utc_start_time: "2027-03-01T15:00:00Z", utc_end_time: "2027-03-01T16:00:00Z" } }
    end
    let!(:record) { create(:staff_unavailability, user: admin) }

    it "answers a create, update and delete with the stream" do
      expect { post staff_unavailabilities_path, params: attrs, headers: from_calendar }.to change(StaffUnavailability, :count).by(1)
      expect_stream("Unavailability created.")
      patch staff_unavailability_path(record), params: attrs, headers: from_calendar
      expect_stream("Unavailability updated successfully.")
      delete staff_unavailability_path(record), headers: from_calendar
      expect_stream("Unavailability deleted.")
    end

    it "answers a refused create with the alert in the dialog and saves nothing" do
      weekly = attrs.deep_merge(staff_unavailability: { recurrence_rule: "DTSTART:20270301T150000Z\nRRULE:FREQ=WEEKLY" })
      expect { post staff_unavailabilities_path, params: weekly, headers: turbo }.not_to change(StaffUnavailability, :count)
      expect_refusal("Failed to create unavailability")
    end

    it "answers a scoped delete with the stream" do
      delete delete_with_scope_staff_unavailability_path(record), params: { scope: "all" }, headers: turbo
      expect_stream("Unavailability deleted.")
    end

    it "refuses an update of a one-off entry whose times cannot be read, and keeps the record" do
      bad = { staff_unavailability: { title: "Moved", utc_start_time: "not a time", utc_end_time: "" } }
      patch staff_unavailability_path(record), params: bad, headers: turbo
      expect_refusal("Failed to update")
      expect(record.reload.title).to eq("Unavailable")
    end

    context "with a repeating entry" do
      let(:repeating) do
        create(:staff_unavailability, user: admin, start_time: Time.utc(2027, 4, 5, 14), end_time: Time.utc(2027, 4, 5, 15),
                                      recurrence_rule: "DTSTART:20270405T140000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=4")
      end

      it "answers an invalid delete scope with the alert" do
        delete delete_with_scope_staff_unavailability_path(repeating), params: { scope: "other" }, headers: turbo
        expect_refusal("Invalid delete scope: other")
      end

      it "refuses a delete of a series whose stored rule no longer validates, and keeps the rule" do
        hourly = "DTSTART:20270405T140000Z\nRRULE:FREQ=HOURLY;COUNT=3"
        repeating.update_column(:recurrence_rule, hourly)
        delete delete_with_scope_staff_unavailability_path(repeating), params: { scope: "single", start_date: "2027-04-05T14:00:00Z" }, headers: turbo
        expect_refusal("Failed to update")
        expect(repeating.reload.recurrence_rule).to eq(hourly)
      end

      it "returns an admin who came from the admin calendar to it, and any other page to the staff page" do
        delete delete_with_scope_staff_unavailability_path(repeating), params: { scope: "all" }, headers: { "HTTP_REFERER" => admin_calendar_index_url }
        expect(response).to redirect_to(admin_calendar_index_path)
        other = create(:staff_unavailability, user: admin)
        delete staff_unavailability_path(other), headers: { "HTTP_REFERER" => staff_unavailabilities_url }
        expect(response).to redirect_to(staff_unavailabilities_path)
      end
    end

    it "keeps the redirect for a request that does not ask for a stream" do
      post staff_unavailabilities_path, params: attrs, headers: { "HTTP_REFERER" => admin_calendar_index_url }
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:notice]).to eq("Unavailability created.")
    end
  end
end
