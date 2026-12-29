# frozen_string_literal: true

require "rails_helper"

# What "Publish drafts" and "Delete drafts" would act on, as the admin calendar asks before it shows the question.
RSpec.describe "Admin events drafts", type: :request,
  mutant_expression: %w[
    Admin::EventsController#drafts Admin::EventsController#shown_starts
    Event.drafts_in Event.deletable_drafts_in Event#feed_id
  ] do
  let(:space) { create(:space) }
  let(:admin) { create(:user, :admin, booking_approval: true) }
  let(:range) { { view_start_date: "2027-04-04T00:00:00", view_end_date: "2027-04-11T00:00:00" } }

  def sign_in(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
  end

  def event_at(title, start, **attrs)
    create(:event, :draft, space: space, title: title, event_type: "meeting",
                           start_time: start, end_time: start + 1.hour, **attrs)
  end

  def ids_of(*events) = events.map { |event| "event-#{event.id}" }

  describe "as an admin" do
    before { sign_in(admin) }

    it "lists the drafts of the range for each button, repeating ones for publishing only" do
      from = Time.zone.local(2027, 4, 4)
      to = Time.zone.local(2027, 4, 11)
      event_at("Before", from - 1.second)
      first = event_at("First", from)
      rule = "DTSTART:20270405T040000Z\nRRULE:FREQ=WEEKLY;BYDAY=MO"
      repeating = event_at("Repeating", from + 1.day, recurrence_rule: rule)
      event_at("After", to)
      at = { start_time: from + 2.days, end_time: from + 2.days + 1.hour }
      create(:event, space: space, title: "Live", draft: false, **at)
      create(:event, :draft, title: "Elsewhere", **at)

      get drafts_admin_events_path(space), params: range

      expect(response.parsed_body.keys).to contain_exactly("publish", "delete")
      publish = response.parsed_body["publish"]
      expect(publish).to match_array(ids_of(first, repeating))
      expect(response.parsed_body["delete"]).to match_array(ids_of(first))
    end

    it "names each draft as the events feed does" do
      draft = event_at("Once", Time.zone.local(2027, 4, 5, 10))

      get json_admin_events_path(id: space.id), params: { start: range[:view_start_date], end: range[:view_end_date] }
      drawn = response.parsed_body.flat_map { |group| group["events"] }.map { |row| row["id"] }
      get drafts_admin_events_path(space), params: range

      expect(response.parsed_body).to eq("publish" => drawn, "delete" => drawn)
      expect(drawn).to eq(ids_of(draft))
    end

    # The dialog stores no rule as an empty string.
    it "counts a draft with an empty repeat rule as one that does not repeat" do
      draft = event_at("Once", Time.zone.local(2027, 4, 5, 10), recurrence_rule: "")

      get drafts_admin_events_path(space), params: range

      expect(response.parsed_body["delete"]).to match_array(ids_of(draft))
    end

    %i[view_start_date view_end_date].each do |date|
      it "answers 400 without #{date}, and leaves no message for the next page" do
        get drafts_admin_events_path(space), params: range.except(date)

        expect(response).to have_http_status(:bad_request)
        expect(flash[:alert]).to be_nil
      end
    end
  end

  it "sends a guest to sign in" do
    get drafts_admin_events_path(space), params: range

    expect(response).to redirect_to(login_path(back_to: request.fullpath))
  end

  it "shows a staff member who is not an admin nothing" do
    sign_in(create(:user, :staff))
    get drafts_admin_events_path(space), params: range

    expect(response).to redirect_to(root_path)
  end
end
