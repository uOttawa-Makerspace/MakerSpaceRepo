# frozen_string_literal: true

require "rails_helper"

# An unexpected error a user is shown a reference for is recorded with that reference (ErrorReporting::RecordedErrorSubscriber,
  # RecordedError), and never with the request's parameters or query string; recording never breaks the answer.
RSpec.describe "Recorded errors",
  type: :request,
  mutant_expression: ["RecordedError*", "ErrorReporting::RecordedErrorSubscriber*", "ErrorsController*"] do
  include ContentSpecHelpers
  include ActiveSupport::Testing::TimeHelpers

  let(:now) { Time.zone.local(2026, 11, 10, 14, 30) }
  let(:reference) { response.headers["X-Request-Id"].first(8) }

  around { |example| travel_to(now) { example.run } }

  # Runs the request the way production does: exceptions rendered by the exceptions app, no debug page.
  def with_production_error_pages
    env_config = Rails.application.env_config
    previous = env_config.slice("action_dispatch.show_exceptions", "action_dispatch.show_detailed_exceptions")
    begin
      env_config["action_dispatch.show_exceptions"] = :all
      env_config["action_dispatch.show_detailed_exceptions"] = false
      yield
    ensure
      env_config.merge!(previous)
    end
  end

  describe "an unhandled error on a page" do
    before do
      allow_any_instance_of(StaticPagesController).to receive(:home).and_raise(RuntimeError, "home broke\nsecond line")
    end

    it "records the reference the error page showed, with the failed action, path and user" do
      user = content_login!(create(:user, :regular_user))
      with_production_error_pages { get root_path, params: { secret_param: "hunter2-value" } }

      expect(response).to have_http_status(:internal_server_error)
      expect(response.body).to include(reference)
      expect(RecordedError.sole).to have_attributes(
        reference: reference, request_id: response.headers["X-Request-Id"], error_class: "RuntimeError",
        message: "home broke", source: "static_pages#home", http_method: "GET", path: "/", user_id: user.id,
        handled: false, occurred_at: now
      )
    end

    it "stores neither the parameters nor the query string" do
      with_production_error_pages { get "/?secret_param=hunter2-value", params: { other: "hunter3-value" } }
      expect(RecordedError.sole.user_id).to be_nil
      stored = RecordedError.sole.attributes.values.join(" ")
      expect(stored).not_to include("hunter2", "hunter3", "secret_param", "?")
    end

    it "records the original method and path of a failed POST" do
      content_login!(create(:user, :regular_user))
      learning_module = create(:learning_module, training: create(:training))
      allow(LearningModuleTrack).to receive(:for_user_and_module!).and_raise(RuntimeError, "boom")
      with_production_error_pages do
 post start_learning_module_track_index_path(learning_module_id: learning_module.id) end
      expect(response).to have_http_status(:internal_server_error)
      expect(RecordedError.sole).to have_attributes(
        http_method: "POST", path: "/learning_module_track/start", source: "learning_module_track#start"
      )
    end

    it "records the error once" do
      with_production_error_pages { get root_path, headers: { "Accept" => "application/json" } }
      expect(response.parsed_body["reference"]).to eq(reference)
      expect(RecordedError.where(reference: reference).count).to eq(1)
    end

    it "still shows the error page when recording fails, and logs a warning" do
      allow(RecordedError).to receive(:record!).and_raise(ActiveRecord::StatementInvalid, "no table")
      allow(Rails.logger).to receive(:warn)
      with_production_error_pages { get root_path }
      expect(response).to have_http_status(:internal_server_error)
      expect(response.body).to include(reference)
      expect(Rails.logger).to have_received(:warn).with(/ErrorReporting::RecordedErrorSubscriber failed: ActiveRecord::StatementInvalid/)
      expect(RecordedError.count).to eq(0)
    end
  end

  it "records an error raised before any controller ran as from the middleware, with no user" do
    content_login!(create(:user, :regular_user))
    allow_any_instance_of(ActionDispatch::ContentSecurityPolicy::Middleware).to receive(:call)
      .and_raise(RuntimeError, "middleware broke")
    with_production_error_pages { get "/help?q=hunter2-value" }
    expect(response).to have_http_status(:internal_server_error)
    expect(RecordedError.sole).to have_attributes(
      reference: reference, source: "middleware", user_id: nil, path: "/help", http_method: "GET", handled: false
    )
  end

  it "does not record an expected refusal (a 404)" do
    with_production_error_pages { get "/no/such/page" }
    expect(response).to have_http_status(:not_found)
    expect(RecordedError.count).to eq(0)
  end

  describe "a handled error reported with report_unexpected" do
    let(:learning_module) { create(:learning_module, training: create(:training)) }

    it "records the reference quoted in the flash message, with the action and the user" do
      user = content_login!(create(:user, :regular_user))
      allow(LearningModuleTrack).to receive(:for_user_and_module!).and_raise(ActiveRecord::StatementInvalid,
        "db hiccup")
      post start_learning_module_track_index_path(learning_module_id: learning_module.id),
        params: { note: "hunter2-value" }

      expect(flash[:alert]).to include("quote reference #{reference}")
      recorded = RecordedError.sole
      expect(recorded).to have_attributes(
        reference: reference, error_class: "ActiveRecord::StatementInvalid", message: "db hiccup",
        source: "learning_module_track#start", http_method: "POST", user_id: user.id, handled: true
      )
      expect(recorded.path).to eq("/learning_module_track/start")
      expect(recorded.attributes.values.join(" ")).not_to include("hunter2")
    end
  end

  describe "the /api/v1 JSON 500",
           mutant_expression: ["Api::V1::BaseController#loaded_user", "RecordedError*",
                               "ErrorReporting::RecordedErrorSubscriber*", "ErrorsController*"] do
    around do |example|
      previous = Api::V1::BaseController.json_internal_errors
      Api::V1::BaseController.json_internal_errors = true
      example.run
    ensure
      Api::V1::BaseController.json_internal_errors = previous
    end

    it "records the reference of the JSON error, with the action and the token's user" do
      user = create(:user)
      allow(ApiAccessToken).to receive(:user_for).and_return(user)
      allow(Api::V1::UserSerializer).to receive(:call).and_raise(RuntimeError, "serializer broke")
      get "/api/v1/session", headers: { "Authorization" => "Bearer x" }

      expect(response).to have_http_status(:internal_server_error)
      expect(response.parsed_body.dig("error", "reference")).to eq(reference)
      expect(RecordedError.sole).to have_attributes(
        reference: reference, error_class: "RuntimeError", message: "serializer broke",
        source: "api/v1/sessions#show", http_method: "GET", path: "/api/v1/session", user_id: user.id, handled: true
      )
    end
  end
end
