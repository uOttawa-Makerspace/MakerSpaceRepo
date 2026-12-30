# frozen_string_literal: true

require "rails_helper"

# What a save or delete from a calendar dialog makes of each parameter it posts, on both calendars where both read it.
# Monday 5 April 2027, 10:00 to 11:00 Toronto time.
RSpec.describe "Calendar dialog parameters", type: :request do
  let(:space) { create(:space) }
  let(:admin) { create(:user, :admin) }
  let(:turbo) { { "Accept" => "text/vnd.turbo-stream.html" } }
  let(:times) { { start_time: Time.utc(2027, 4, 5, 14), end_time: Time.utc(2027, 4, 5, 15) } }
  let(:rule) { "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO" }
  let(:ten) { { utc_start_time: "2027-04-05T14:00:00Z", utc_end_time: "2027-04-05T15:00:00Z" } }
  let(:own_day) { "2027-04-05T14:00:00Z" }
  let(:later_day) { "2027-04-19T14:00:00Z" }
  let(:event) { create(:event, space: space, created_by: admin, title: "Kept", **times) }
  let(:unavailability) { create(:staff_unavailability, user: admin, title: "Kept", **times) }

  before { post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" } }

  def save(record, fields: {}, headers: turbo, **params)
    sent = { title: "Renamed", **ten, **fields }
    if record.is_a?(Event)
      posted = { event: { event_type: "meeting", space_id: space.id, **sent }, **params }
      patch admin_event_path(record), params: posted, headers: headers
    else
      patch staff_unavailability_path(record), params: { staff_unavailability: sent, **params }, headers: headers
    end
  end

  def delete_day(record, **params)
    path = if record.is_a?(Event)
             delete_with_scope_admin_event_path(record)
           else
             delete_with_scope_staff_unavailability_path(record)
           end
    delete path, params: params, headers: turbo
  end

  def stored(record) = record.class.find(record.id)

  def alert_text
    Nokogiri::HTML5.fragment(response.body).at_css('turbo-stream[target="calendar_dialog_alert"] .alert-danger')&.text
  end

  def expect_saved
    expect(response.body).to include("calendar-saved")
    expect(alert_text).to be_nil
  end

  def expect_refused(message)
    expect(response).to have_http_status(:ok)
    expect(alert_text).to include(message)
    expect(response.body).not_to include("calendar-saved")
  end

  def expect_changed = expect_refused(I18n.t("calendar_dialog.entry_changed"))

  describe "an entry or person that is not there", mutant_expression: "CalendarDialog#refuse_gone_entry" do
    it "is said inside the dialog for a stream, and is the 404 page for any other request" do
      id = event.id
      event.destroy!

      save(event)
      expect_refused(I18n.t("calendar_dialog.entry_gone"))

      patch admin_event_path(id), params: { event: ten }
      expect(response).to have_http_status(:not_found)
    end

    it "is said in the signed-in person's language" do
      admin.update!(locale: "fr")
      event.destroy!

      save(event)

      expect_refused(I18n.t("calendar_dialog.entry_gone", locale: :fr))
    end

    # No dialog looks anything else up: the answer for that is stated here through the lookup itself.
    it "is the 404 for anything a dialog does not name" do
      allow(Event).to receive(:find).and_raise(ActiveRecord::RecordNotFound.new(nil, "Space"))

      save(event)

      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include("turbo-stream")
    end
  end

  describe "what a save answers", mutant_expression: "CalendarDialog#dialog_done" do
    it "closes the dialog with the notice, and scrolls nothing into view" do
      save(event)

      expect_saved
      expect(response.body).to include("Event updated successfully.")
      expect(response.body).not_to include("calendar-saved-reveal")
      expect(response.body).not_to include("alert-danger")

      get admin_calendar_index_path
      expect(response.body).not_to include("Event updated successfully.")
    end

    it "brings the message into view after a day of a published series was changed" do
      event.update!(recurrence_rule: rule, draft: false)

      save(event, update_scope: "this", start_date: own_day)

      expect(response.body).to include('data-calendar-saved-reveal-value="true"')
    end

    it "shows a refusal inside the dialog" do
      save(event, update_scope: "this", start_date: later_day, fields: { recurrence_rule: "" })

      expect_changed
    end

    it "redirects any other request with the notice or the alert" do
      save(event, headers: {})
      expect(response).to redirect_to(admin_calendar_index_path)
      expect(flash[:notice]).to eq("Event updated successfully.")

      save(event, headers: {}, update_scope: "this", start_date: later_day)
      expect(flash[:alert]).to eq(I18n.t("calendar_dialog.entry_changed"))
    end
  end

  describe "a repeat posted to a single entry",
           mutant_expression: ["CalendarDialog#series_page_repeat?", "CalendarDialog#keep_dialog_repeat?"] do
    it "is refused from a page that showed a series, on both calendars" do
      [event, unavailability].each do |record|
        save(record, fields: { recurrence_rule: rule }, update_scope: "this", start_date: own_day)

        expect_changed
        expect(stored(record)).to have_attributes(title: "Kept", recurrence_rule: nil)
      end
    end

    it "is stored when the page showed no series, and not looked at when the page left the repeat alone" do
      [event, unavailability].each do |record|
        save(record, fields: { recurrence_rule: rule }, update_scope: "this", keep_series_repeat: "1")
        expect_saved
        expect(stored(record)).to have_attributes(title: "Renamed", recurrence_rule: nil)

        # any scope but "this", or none
        save(record, fields: { recurrence_rule: rule }, update_scope: "non-recurring")
        expect_saved
        expect(stored(record).recurrence_rule).to eq(rule)

        stored(record).update!(recurrence_rule: nil)
        save(record, fields: { recurrence_rule: rule })
        expect_saved
        expect(stored(record).recurrence_rule).to eq(rule)
      end
    end

    it "is no repeat when blank" do
      [event, unavailability].each do |record|
        save(record, fields: { recurrence_rule: "" }, update_scope: "this", start_date: own_day)

        expect_saved
      end
    end
  end

  describe "the repeat fields of a series",
           mutant_expression: ["CalendarDialog#series_repeat", "CalendarDialog#keep_dialog_repeat?"] do
    let(:daily) { "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=DAILY" }

    before { [event, unavailability].each { |record| record.update!(recurrence_rule: rule) } }

    it "are not written when the dialog left them as it filled them" do
      [event, unavailability].each do |record|
        save(record, fields: { recurrence_rule: daily }, update_scope: "all", keep_series_times: "1",
                     keep_series_repeat: "1")

        expect(stored(record)).to have_attributes(title: "Renamed", recurrence_rule: rule)
      end
    end

    it "are written when the dialog marks them as changed, or not at all" do
      [event, unavailability].product([{}, { keep_series_repeat: "0" }]).each do |record, mark|
        stored(record).update!(recurrence_rule: rule)

        save(record, fields: { recurrence_rule: daily }, update_scope: "all", keep_series_times: "1", **mark)

        expect(stored(record).recurrence_rule).to eq(daily)
      end
    end

    it "keep the days taken out, at the new time, when only the time changed" do
      at_eleven = rule.sub("T100000", "T110000")

      [event, unavailability].each do |record|
        record.update!(recurrence_rule: "#{rule}\nEXDATE:20270412T140000Z")

        save(record, fields: { recurrence_rule: at_eleven, utc_start_time: "2027-04-05T15:00:00Z",
                               utc_end_time: "2027-04-05T16:00:00Z" }, update_scope: "all")

        expect(stored(record).recurrence_rule).to eq("#{at_eleven}\nEXDATE:20270412T150000Z")
      end
    end
  end

  describe "a delete from a page that shows a single entry, or showed it as a series",
           mutant_expression: ["CalendarDialog#removing_opened_day",
                               "Staff::UnavailabilitiesController#delete_with_scope"] do
    it "deletes it on its own day or with no day named, whether or not a scope is posted" do
      [{}, { start_date: own_day }, { scope: "single", start_date: own_day }].each do |params|
        [create(:event, space: space, created_by: admin, **times),
         create(:staff_unavailability, user: admin, **times)].each do |record|
          delete_day(record, **params)

          expect_saved
          expect(record.class.exists?(record.id)).to be(false)
        end
      end
    end

    it "deletes it for All events whatever day is named" do
      [later_day, "someday"].each do |day|
        [create(:event, space: space, created_by: admin, **times),
         create(:staff_unavailability, user: admin, **times)].each do |record|
          delete_day(record, scope: "all", start_date: day)

          expect(record.class.exists?(record.id)).to be(false)
        end
      end
    end

    it "keeps it for another day, and for a day that is no time" do
      { later_day => "calendar_dialog.entry_changed",
        "someday" => "admin_events.start_date_required" }.each do |day, key|
        [event, unavailability].each do |record|
          delete_day(record, scope: "single", start_date: day)

          expect_refused(I18n.t(key))
          expect(record.class.exists?(record.id)).to be(true)
        end
      end
    end

    it "names the scope it cannot read of a series, a missing one too" do
      unavailability.update!(recurrence_rule: rule)

      { { scope: "other" } => "Invalid delete scope: other", {} => "Invalid delete scope: " }.each do |params, text|
        delete_day(unavailability, **params)

        expect_refused(text)
        expect(stored(unavailability).recurrence_rule).to eq(rule)
      end
    end
  end

  describe "a save or delete that is refused", mutant_expression: "CalendarDialog#save_or_refuse" do
    it "says the entry changed and reports no save" do
      [event, unavailability].each do |record|
        save(record, update_scope: "this", start_date: later_day)
        expect_changed

        record.update!(recurrence_rule: rule)
        delete_day(record, scope: "single", start_date: "2027-04-06T14:00:00Z")
        expect_changed
      end
    end

    it "says what is wrong with the record and reports no save" do
      [event, unavailability].each do |record|
        save(record, fields: { utc_end_time: "2027-04-05T13:00:00Z" })

        expect_refused("Failed to update")
        expect(stored(record).title).to eq("Kept")
      end
    end
  end

  describe "a new unavailability", mutant_expression: "Staff::UnavailabilitiesController#create" do
    it "stores no repeat for a blank one" do
      post staff_unavailabilities_path, params: { staff_unavailability: { title: "Away", recurrence_rule: "", **ten } },
                                        headers: turbo

      expect_saved
      expect(StaffUnavailability.sole).to have_attributes(title: "Away", recurrence_rule: nil, user_id: admin.id)
    end
  end

  describe "the type and person posted with a change",
           mutant_expression: "Staff::UnavailabilitiesController#refusal_of_change" do
    it "may be left out, blank, or what the entry has" do
      [{}, { event_type: "" }, { event_type: "unavailability", user_id: admin.id.to_s }].each do |fields|
        unavailability.update!(title: "Kept")

        save(unavailability, fields: fields)

        expect_saved
        expect(stored(unavailability)).to have_attributes(title: "Renamed", user_id: admin.id)
      end
    end

    # The admin calendar is refused before this for naming nobody; a staff member's own save is not.
    it "takes a blank person from a staff member for their own entry" do
      owner = create(:user, :staff)
      own = create(:staff_unavailability, user: owner, **times)
      post login_authentication_path, params: { username_email: owner.username, password: "asa32A353#" }

      save(own, fields: { user_id: "" })

      expect_saved
      expect(stored(own)).to have_attributes(title: "Renamed", user_id: owner.id)
    end

    it "may not be another type" do
      save(unavailability, fields: { event_type: "meeting" })

      expect_refused("Cannot change an unavailability to another event type.")
      expect(stored(unavailability).title).to eq("Kept")
    end

    it "may not be another person, nor no person's number" do
      [create(:user, :staff).id.to_s, "somebody"].each do |person|
        save(unavailability, fields: { user_id: person })

        expect_refused(I18n.t("calendar_dialog.person_locked"))
        expect(stored(unavailability)).to have_attributes(title: "Kept", user_id: admin.id)
      end
    end
  end
end
