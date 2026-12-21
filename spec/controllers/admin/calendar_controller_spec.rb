require "rails_helper"

RSpec.describe Admin::CalendarController, type: :controller do
  render_views

  let!(:space) { create(:space) }
  let!(:admin_user) { create(:user, :admin, space: space) }
  let!(:staff_members) { create_list(:user, 2, :staff) }
  let!(:staff_space) do
    create(:staff_space, user: staff_members.first, space: space, color: "#FF00FF")
  end

  before do
    session[:user_id] = admin_user.id
    session[:expires_at] = DateTime.tomorrow.end_of_day
  end

  # describe "GET #index" do
  #   it "renders the index template with assigned variables" do
  #     get :index
  #     expect(response).to be_successful
  #     expect(assigns(:spaces)).to include(space)
  #     expect(assigns(:colors)).to all(include(:name, :color, :id))
  #   end
  # end

  describe "GET #unavailabilities_json" do
    let!(:recent_unavail) do
      create(
        :staff_unavailability,
        user: staff_members.first,
        start_time: 1.day.from_now,
        end_time: 1.day.from_now + 2.hours,
        title: "Out for appointment"
      )
    end

    let!(:old_unavail) do
      create(
        :staff_unavailability,
        user: staff_members.first,
        start_time: 3.months.ago,
        end_time: 3.months.ago + 2.hours,
        recurrence_rule: nil,
        title: "Old PTO"
      )
    end

#     it "returns current unavailabilities JSON for valid space" do
#       get :unavailabilities_json, params: { id: space.id }, format: :json
#       expect(response).to be_successful
#       json = JSON.parse(response.body)
#       expect(json.first["unavailabilities"].map do |u|
#  u["title"] end).to include("🚫 #{staff_members.first.name} - Out for appointment")
#     end

    # it "skips old unavailabilities without recurrence" do
    #   get :unavailabilities_json, params: { id: space.id }, format: :json
    #   titles = JSON.parse(response.body).first["unavailabilities"].map { |u| u["title"] }
    #   expect(titles).not_to include("🚫 #{staff_members.first.name} - Old PTO")
    # end
  end

  describe "GET #imported_calendars_json" do
    let!(:calendar_record) do
      create(
        :staff_needed_calendar,
        space: space,
        calendar_url: "http://example.com/fake.ics",
        name: "Test Calendar",
        color: "#123456"
      )
    end

    before do
      ics = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN", "BEGIN:VEVENT", "UID:a@ics.test", "DTSTAMP:20270101T000000Z",
             "DTSTART:20990105T150000Z", "DTEND:20990105T160000Z", "SUMMARY:Event A", "END:VEVENT", "END:VCALENDAR"].join("\r\n")
      allow(IcsFetcher).to receive(:get).with("http://example.com/fake.ics", any_args).and_return(ics)
    end

    it "returns the calendar's events in the range" do
      get :imported_calendars_json, params: { id: space.id, start: "2099-01-04", end: "2099-01-11" }, format: :json
      expect(response).to be_successful
      json = JSON.parse(response.body)
      expect(json.first["events"].first["title"]).to eq("Event A")
    end
  end

  describe "POST #update_color" do
    it "updates the staff color if valid" do
      # colours are saved in the space the calendar shows, which must be one the admin is staffed in
      create(:staff_space, user: admin_user, space: space)
      post :update_color, params: {
        user_id: staff_members.first.id,
        color: "#00FF00"
      }
      expect(response).to be_successful
      expect(response.parsed_body).to eq("status" => "ok")
      expect(staff_space.reload.color).to eq("#00ff00")
    end

    it "does not update without color" do
      post :update_color, params: {
        user_id: staff_members.first.id
      }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("No colour was chosen.")
    end

    it "does not update if user not in space" do
      other_user = create(:user, :staff)
      post :update_color, params: {
        user_id: other_user.id,
        color: "#00FF00"
      }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body["error"]).to eq("That staff member is not on this space.")
    end
  end
end
