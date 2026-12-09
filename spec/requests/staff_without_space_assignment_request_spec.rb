# frozen_string_literal: true

require "rails_helper"

# Production's shape: 48 of its 90 staff have a saved space but no staff_spaces
# row. Assignments colour the calendars and list shifts; they do not decide where
# staff may work. The :staff factory trait assigns the space it creates, so this
# user is built without the trait to keep the production shape.
RSpec.describe "Staff with a saved space and no space assignment", type: :request do
  include SpacesSpecHelpers
  include StaffDashboardSpecHelpers

  let!(:space) { create(:space) }
  let!(:other_space) { create(:space) }
  let(:visitor) { create(:user, :regular_user) }
  let(:json_headers) { { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" } }
  let(:staff) { create(:user, role: "staff", space: space) }

  before do
    expect(StaffSpace.where(user_id: staff.id)).to be_empty
    log_in!(staff)
  end

  def active_sessions(target = space) = LabSession.where(user: visitor, space: target).active.count

  it "opens the staff dashboard on the saved space" do
    get staff_dashboard_index_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(I18n.t("common.no_assigned_spaces"))
    expect(response.body).to include(space.name)
  end

  it "signs a user in and out from the dashboard" do
    expect { put "/staff_dashboard/add_users", params: { added_users: visitor.username }, as: :json }
      .to change { active_sessions }.from(0).to(1)
    expect(response).to have_http_status(:ok)

    put "/staff_dashboard/remove_users", params: { dropped_users: [visitor.username] }, as: :json
    expect(response).to have_http_status(:ok)
    expect(active_sessions).to eq(0)
  end

  it "uses the kiosk for the saved space and for another space" do
    [space, other_space].each do |target|
      get kiosk_path(target.id)
      expect(response).to have_http_status(:ok)
      expect { post kiosk_sign_email_path(target.id), params: { visitor: visitor.username, entering: "true" } }
        .to change { active_sessions(target) }.from(0).to(1)
      post kiosk_sign_email_path(target.id), params: { visitor: visitor.username, leaving: "true" }
      expect(active_sessions(target)).to eq(0)
    end
  end

  describe "the /api/v1 presence endpoint" do
    let(:token_headers) { json_headers.merge("Authorization" => "Bearer #{ApiAccessToken.issue(staff).first}") }

    it "lists, signs in and signs out" do
      get "/api/v1/spaces/#{space.id}/presence", headers: token_headers
      expect(response).to have_http_status(:ok)

      expect { post "/api/v1/spaces/#{space.id}/presence", params: { username: visitor.username }.to_json, headers: token_headers }
        .to change { active_sessions }.from(0).to(1)
      expect(response).to have_http_status(:no_content)

      delete "/api/v1/spaces/#{space.id}/presence/#{visitor.username}", headers: token_headers
      expect(response).to have_http_status(:no_content)
      expect(active_sessions).to eq(0)
    end
  end
end
