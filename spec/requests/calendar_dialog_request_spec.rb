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
      expect_stream("This event occurrence updated successfully.")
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

  describe "cutting a series that changed after the request read it" do
    it "works from the stored rule, so the later cut is not written over it, and records the editor" do
      stale = Event.find(series.id)
      cut_elsewhere = "DTSTART;TZID=America/Toronto:20270405T100000\nRRULE:FREQ=WEEKLY;BYDAY=MO;UNTIL=20270419T035959Z"
      series.update!(recurrence_rule: cut_elsewhere)
      stored = series.recurrence_rule
      allow(Event).to receive(:find).and_return(stale)

      delete delete_with_scope_admin_event_path(series),
             params: { scope: "following", start_date: "2027-04-26T14:00:00Z" }, headers: turbo

      expect_stream("This and following deleted.")
      expect(Event.where(id: series.id).pick(:recurrence_rule, :updated_by_id)).to eq([stored, admin.id])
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
