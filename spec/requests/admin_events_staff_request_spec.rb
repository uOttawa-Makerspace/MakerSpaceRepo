# frozen_string_literal: true

require "rails_helper"

# Who is assigned to an event after the dialog saves it. A save removes only the people the dialog showed
# (`shown_staff`) and no longer has chosen; who stays keeps the row. A page from before that field was sent removes
# only people the space's staff list holds.
RSpec.describe "Admin events: the people of an event through a save", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:space) { create(:space) }
  let(:admin) { create(:user, :admin, name: "Ada Admin", booking_approval: true) }
  let(:series_rule) { "DTSTART:20250505T150000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=5" }

  let(:listed) { listed_staff("Lina Listed") }
  let(:other_listed) { listed_staff("Omar Other") }
  # staff once, with no row in this space any more
  let(:former) { create(:user, :staff, name: "Frank Former") }
  let(:member) { create(:user, :regular_user, name: "Mina Member") }
  let(:deleted) { create(:user, :staff, name: "Dana Deleted") }

  let(:event) { create(:event, space: space, event_type: "meeting", title: "Meeting", draft: false) }

  before do
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
    allow(Google::Apis::CalendarV3::CalendarService).to receive(:new).and_raise("Google must not be called")
  end

  def listed_staff(name)
    create(:user, :staff, name: name).tap { |user| create(:staff_space, user: user, space: space) }
  end

  def assign(record, *users) = users.map { |user| create(:event_assignment, event: record, user: user) }

  def assigned_to(record) = EventAssignment.where(event_id: record.id).order(:id).pluck(:user_id)

  def rows_of(record) = EventAssignment.where(event_id: record.id).order(:id).pluck(:id, :user_id, :created_at)

  def form_of(record, chosen:, shown:, **overrides)
    params = { event: { event_type: "meeting", title: "Titled", description: "Desc", space_id: space.id,
                        utc_start_time: record.start_time.utc.iso8601, utc_end_time: record.end_time.utc.iso8601,
                        recurrence_rule: record.recurrence_rule }.merge(overrides) }
    params[:staff_select] = chosen.map(&:id) if chosen.any?
    # the empty value is always sent by the dialog
    params[:shown_staff] = ["", *shown.map(&:id)] unless shown.nil?
    params
  end

  def save(record, chosen:, shown:, **params)
    patch admin_event_path(record), params: form_of(record, chosen: chosen, shown: shown).merge(params)
  end

  def expect_saved = expect(flash[:notice]).to(match(/updated successfully/))

  describe "a single event", mutant_expression: "Admin::EventsController#staff_choice" do
    it "keeps the row of who stays, removes who was taken off and adds one row for who is new" do
      travel_to(1.day.ago) { assign(event, listed, former) }
      kept = rows_of(event).first

      save(event, chosen: [listed, other_listed], shown: [listed, former])

      expect_saved
      expect(rows_of(event).first).to eq(kept)
      expect(assigned_to(event)).to eq([listed.id, other_listed.id])
    end

    it "keeps somebody who was assigned after the dialog was opened" do
      assign(event, listed, other_listed)

      save(event, chosen: [], shown: [listed])

      expect_saved
      expect(assigned_to(event)).to eq([other_listed.id])
    end

    it "leaves off somebody another admin took off after the dialog was opened" do
      save(event, chosen: [listed, other_listed], shown: [listed])

      expect_saved
      expect(assigned_to(event)).to eq([other_listed.id])
    end

    it "keeps them when the dialog showed nobody" do
      assign(event, other_listed)

      save(event, chosen: [], shown: [])

      expect(assigned_to(event)).to eq([other_listed.id])
    end

    it "keeps a deleted account, which the dialog cannot show" do
      assign(event, deleted, listed)
      deleted.update_columns(deleted: true)

      save(event, chosen: [], shown: [listed])

      expect(assigned_to(event)).to eq([deleted.id])
    end

    it "keeps who was assigned already when their account was deleted while the dialog was open" do
      assign(event, deleted)
      deleted.update_columns(deleted: true)

      save(event, chosen: [deleted], shown: [deleted])

      expect_saved
      expect(assigned_to(event)).to eq([deleted.id])
    end

    it "gives a person posted twice one row" do
      save(event, chosen: [listed, listed], shown: [])

      expect(assigned_to(event)).to eq([listed.id])
    end

    # The dialog offers only the space's staff; the action takes any account, as before.
    it "takes somebody posted who is no staff" do
      save(event, chosen: [member], shown: [])

      expect(assigned_to(event)).to eq([member.id])
    end

    it "keeps every row when the save is refused" do
      assign(event, listed, former)

      expect do
        patch admin_event_path(event),
              params: form_of(event, chosen: [], shown: [listed, former]).merge(staff_select: [0])
      end.not_to(change { rows_of(event) })
      expect(flash[:alert]).to eq("Failed to update event: User must exist")
    end

    it "refuses a choice that is no person's id, and takes nobody off" do
      assign(event, listed)

      patch admin_event_path(event),
            params: form_of(event, chosen: [], shown: [listed]).merge(staff_select: [{ id: other_listed.id.to_s }])

      expect(flash[:alert]).to eq("Failed to update event: User must exist")
      expect(assigned_to(event)).to eq([listed.id])
    end

    it "sends the calendar the people the next opening shows" do
      assign(event, listed, former)

      save(event, chosen: [listed, former], shown: [listed, former])
      get json_admin_events_path(id: space.id), params: { start: event.start_time.iso8601, end: event.end_time.iso8601 }

      row = response.parsed_body.flat_map { |type| type["events"] }.sole
      expect(row.dig("extendedProps", "assignedUsers").pluck("id")).to contain_exactly(listed.id, former.id)
    end
  end

  describe "from a page opened before the dialog said whom it showed",
    mutant_expression: "Admin::EventsController#staff_choice" do
    it "keeps who is assigned, not posted and not on the space's staff list" do
      assign(event, former, member, listed, other_listed, deleted)
      deleted.update_columns(deleted: true)

      save(event, chosen: [other_listed], shown: nil)

      expect_saved
      expect(assigned_to(event)).to eq([former.id, member.id, other_listed.id, deleted.id])
    end
  end

  describe "a series" do
    let(:series) do
      create(:event, space: space, event_type: "meeting", title: "Meeting", draft: false, recurrence_rule: series_rule,
                     start_time: Time.utc(2025, 5, 5, 15), end_time: Time.utc(2025, 5, 5, 16))
    end
    let(:occurrence) { { utc_start_time: "2025-05-12T15:00:00Z", utc_end_time: "2025-05-12T16:00:00Z" } }

    before { deleted }

    def update_one(chosen:, shown:)
      patch admin_event_path(series), params: form_of(series, chosen: chosen, shown: shown, **occurrence)
        .merge(update_scope: "this", start_date: "2025-05-12T15:00:00Z")
      Event.order(:id).last
    end

    it "Update all: keeps the rows of who stays and of who the dialog could not show" do
      assign(series, listed, former, deleted)
      deleted.update_columns(deleted: true)
      kept = rows_of(series).drop(1)

      save(series, chosen: [former], shown: [listed, former], update_scope: "all")

      expect_saved
      expect(rows_of(series)).to eq(kept)
    end

    it "Update this event only: the one-off gets the people of the form and those it could not show" do
      assign(series, listed, former, deleted, other_listed)
      deleted.update_columns(deleted: true)
      newcomer = listed_staff("Nora New")

      # other_listed was assigned after the dialog was opened
      one_off = update_one(chosen: [former, newcomer], shown: [listed, former])

      expect(flash[:notice]).to eq(I18n.t("admin_events.occurrence_now_draft"))
      expect(one_off).not_to eq(series)
      expect(assigned_to(one_off)).to contain_exactly(former.id, deleted.id, other_listed.id, newcomer.id)
      expect(assigned_to(series)).to eq([listed.id, former.id, deleted.id, other_listed.id])
    end

    it "Update this event only from an earlier page: keeps who is not on the space's staff list" do
      assign(series, listed, former)

      one_off = update_one(chosen: [other_listed], shown: nil)

      expect(assigned_to(one_off)).to contain_exactly(former.id, other_listed.id)
    end
  end

  describe "a new unavailability", mutant_expression: "Staff::UnavailabilitiesController#require_a_named_person" do
    let(:entry) do
      { title: "Class", utc_start_time: "2027-03-01T15:00:00Z", utc_end_time: "2027-03-01T16:00:00Z" }
    end
    let(:dialog) { { "Accept" => "text/vnd.turbo-stream.html", "Referer" => admin_calendar_index_url } }

    it "is refused when the admin calendar names nobody" do
      expect do
        post staff_unavailabilities_path, params: { staff_unavailability: entry.merge(user_id: "") }, headers: dialog
      end.not_to change(StaffUnavailability, :count)

      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to eq("Select a person for the unavailability. Nothing was saved.")
      expect(response.body).to include('target="calendar_dialog_alert"')
    end

    it "is refused for one that is there already" do
      stored = create(:staff_unavailability, user: listed)

      patch staff_unavailability_path(stored), headers: dialog,
                                               params: { staff_unavailability: entry.merge(user_id: "") }

      expect(flash[:alert]).to eq("Select a person for the unavailability. Nothing was saved.")
      expect(stored.reload.title).not_to eq("Class")
    end

    it "is the chosen person's" do
      post staff_unavailabilities_path, headers: dialog,
                                        params: { staff_unavailability: entry.merge(user_id: listed.id) }

      expect(StaffUnavailability.sole.user_id).to eq(listed.id)
    end

    it "says so in French" do
      post staff_unavailabilities_path(locale: "fr"), params: { staff_unavailability: entry.merge(user_id: "") },
                                                      headers: dialog

      expect(flash[:alert]).to eq("Choisissez une personne pour l'indisponibilité. Rien n'a été enregistré.")
    end

    it "is the signed-in person's from their own page, which names nobody" do
      post staff_unavailabilities_path, params: { staff_unavailability: entry }

      expect(StaffUnavailability.order(:id).last.user_id).to eq(admin.id)
    end

    it "stays a staff member's own whatever they post for the person" do
      staff = create(:user, :staff)
      post login_authentication_path, params: { username_email: staff.username, password: "asa32A353#" }

      ["", other_listed.id.to_s].each do |user_id|
        post staff_unavailabilities_path, params: { staff_unavailability: entry.merge(user_id: user_id) }
      end

      expect(StaffUnavailability.order(:id).pluck(:user_id)).to eq([staff.id, staff.id])
    end
  end
end
