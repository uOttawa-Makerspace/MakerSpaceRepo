# frozen_string_literal: true

require "rails_helper"

# The shared answers of every /api/v1 controller, pinned as they are: the sign-in, staff and admin gates, staff
# working in any space (nothing is refused: User#workable_spaces is every space for staff), the rate-limit answer,
# the validation answer, and the headers no response lacks. Contract: doc/api/v1/.
RSpec.describe "/api/v1 shared answers", type: :request, mutant_expression: "Api::V1::BaseController*" do
  include ActiveSupport::Testing::TimeHelpers

  let(:json_headers) { { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" } }
  let(:admin) { create(:user, :admin) }
  let(:staff) { create(:user, :staff) }
  let(:regular) { create(:user) }
  let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }
  let(:target) { create(:user) }

  def body = response.parsed_body
  def error = body["error"]
  def auth(user) = { "Authorization" => "Bearer #{ApiAccessToken.issue(user).first}" }
  def api_get(path, as: nil, params: {}) = get(path, params: params, headers: json_headers.merge(as ? auth(as) : {}))
  def api_send(verb, path, payload, as: nil)
    public_send(verb, path, params: payload.to_json, headers: json_headers.merge(as ? auth(as) : {}))
  end

  def expect_error(status, code, message)
    expect(response).to have_http_status(status)
    expect(error).to eq("code" => code, "message" => message, "reference" => response.headers["X-Request-Id"].first(8))
  end

  describe "the sign-in gate" do
    it "answers a guest with 401, the error and a Bearer challenge" do
      api_get "/api/v1/spaces"
      expect_error(:unauthorized, "unauthenticated", "Authentication required")
      expect(response.headers["WWW-Authenticate"]).to eq('Bearer realm="makerepo"')
    end

    it "does not read the cookie session: a signed-in browser session is still a guest here" do
      post login_authentication_path, params: { username_email: staff.username, password: "asa32A353#" }
      expect(response).to redirect_to(root_path)
      api_get "/api/v1/spaces"
      expect(response).to have_http_status(:unauthorized)
    end

    it "never sets a cookie and never lets a response be cached" do
      api_get "/api/v1/spaces", as: staff
      expect(response).to have_http_status(:ok)
      expect(response.headers["Set-Cookie"]).to be_nil
      expect(response.headers["Cache-Control"]).to eq("no-store")
    end
  end

  describe "the staff gate" do
    it "turns away a regular user and a volunteer with 403 and the error" do
      [regular, volunteer].each do |caller|
        api_get "/api/v1/spaces", as: caller
        expect_error(:forbidden, "forbidden", "Not allowed")
      end
    end

    it "lets staff and an admin through" do
      [staff, admin].each do |caller|
        api_get "/api/v1/spaces", as: caller
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe "the admin gate" do
    it "turns away a guest, a regular user, a volunteer and staff, changing nothing" do
      api_send :patch, "/api/v1/users/#{target.id}/role", { role: "staff" }
      expect(response).to have_http_status(:unauthorized)
      [regular, volunteer, staff].each do |caller|
        api_send :patch, "/api/v1/users/#{target.id}/role", { role: "staff" }, as: caller
        expect_error(:forbidden, "forbidden", "Not allowed")
      end
      expect(target.reload.role).to eq("regular_user")
    end

    it "lets an admin through" do
      api_send :patch, "/api/v1/users/#{target.id}/role", { role: "staff" }, as: admin
      expect(response).to have_http_status(:no_content)
    end
  end

  describe "a space of any kind" do
    let!(:space_a) { create(:space, name: "Alpha Lab") }
    let!(:space_b) { create(:space, name: "Beta Lab") }

    it "is open to staff and to an admin: staff may work in every space, so no space is refused" do
      api_get "/api/v1/spaces/#{space_a.id}/presence", as: staff
      expect(response).to have_http_status(:ok)
      api_get "/api/v1/spaces/#{space_b.id}/presence", as: staff
      expect(response).to have_http_status(:ok)
      api_get "/api/v1/spaces/#{space_b.id}/presence", as: admin
      expect(response).to have_http_status(:ok)
    end
  end

  describe "a refusal with a field of its own" do
    it "carries it beside the code, message and reference" do
      regular.admin_lock!
      post "/api/v1/session", params: { login: regular.username, password: "asa32A353#" }.to_json,
                              headers: json_headers
      expect(response).to have_http_status(:locked)
      expect(error.keys).to match_array(%w[code message support_email reference])
      expect(error["support_email"]).to eq("uottawa.makerepo@gmail.com")
    end
  end

  describe "the rate-limit answer" do
    it "is 429 with the error once the user's 60 searches a minute are spent" do
      freeze_time do
        60.times { api_get "/api/v1/users", as: staff, params: { query: "zz" } }
        expect(response).to have_http_status(:ok)
        api_get "/api/v1/users", as: staff, params: { query: "zz" }
        expect_error(:too_many_requests, "rate_limited", "Too many requests")
      end
    end
  end

  describe "the validation answer" do
    it "is 422 with the error and the invalid fields" do
      api_get "/api/v1/users", as: staff, params: { query: " a " }
      expect(response).to have_http_status(:unprocessable_content)
      expect(error.keys).to match_array(%w[code message fields reference])
      expect(error["code"]).to eq("validation_failed")
      expect(error["message"]).to eq("Validation failed")
      expect(error["fields"]).to be_a(Hash).and have_key("query")
    end

    it "is 422 with the message 'Validation failed' and the fields as lists of messages for a record" do
      issue = create(:printer_issue, reporter: staff)
      issue.update_columns(summary: "") # a row the model now refuses to save
      api_send :patch, "/api/v1/printer_issues/#{issue.id}", { active: false }, as: staff
      expect(response).to have_http_status(:unprocessable_content)
      expect(error["code"]).to eq("validation_failed")
      expect(error["message"]).to eq("Validation failed")
      expect(error["fields"]).to eq("summary" => ["This field is required."])
    end
  end
end
