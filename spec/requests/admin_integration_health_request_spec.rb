# frozen_string_literal: true

require "rails_helper"

# The admin "Integrations health" page (Admin::IntegrationHealthsController#show): admins only, read from the app's own
# records, never contacting an outside service (WebMock refuses any real request in specs).
RSpec.describe "Admin integrations health page", type: :request,
                                                 mutant_expression: "Admin::IntegrationHealthsController*" do
  include ActiveSupport::Testing::TimeHelpers

  # The queue tables live in the queue database, which the test environment does not connect to; build them in the
  # example's transaction (Postgres rolls the DDL back with it). Loaded before the clock is frozen.
  before do
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") }
    travel_to(Time.zone.parse("2026-11-18 12:00"))
  end

  after { travel_back }

  let(:page_text) { Nokogiri::HTML(response.body).text.squish }

  it "sends a guest to the login page, back to the page afterwards" do
    get admin_integration_health_path

    expect(response).to redirect_to("/login?back_to=%2Fadmin%2Fintegration_health")
  end

  %i[regular staff].each do |role|
    it "sends #{role == :regular ? 'a regular user' : 'staff'} home without the page" do
      sign_in_as(role)

      get admin_integration_health_path

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
    end
  end

  context "as an admin" do
    before { sign_in_as(:admin) }

    it "shows every service and background check with its level and hint, and links the jobs dashboard" do
      get admin_integration_health_path

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("Shopify", "Help requests (GitHub)", "Google Calendar", "Design Day sheet", "Mail",
                                   "Workers", "Failed jobs")
      expect(page_text).to include("No failed jobs.", "Jobs do not run on Solid Queue in this environment.",
                                   "No scheduled tasks run in this environment.")
    end

    it "shows what it read from the app's records: a failed order and a recent failed job" do
      ProcessedOrder.create!(provider: "shopify", provider_ref: "1001", topic: "orders/paid", payload: {},
                             status: "failed", created_at: 2.hours.ago)
      job_id = SolidQueue::Job.insert_all!([{ class_name: "CardTapJob", queue_name: "default", arguments: "{}" }])
                              .first["id"]
      SolidQueue::FailedExecution.create!(job_id: job_id, error: { exception_class: "RuntimeError", message: "boom" },
                                          created_at: 1.hour.ago)

      get admin_integration_health_path

      expect(page_text).to include("Last paid order received #{I18n.l(2.hours.ago, format: :short).squish}")
      expect(page_text).to include("A job failed in the last day")
      dashboard_links = Nokogiri::HTML(response.body).css("main a[href='/solid_queue'], section a[href='/solid_queue']")
      expect(dashboard_links.map(&:text)).to include("Open the jobs dashboard")
    end

    it "says a setting is set, never its value" do
      smtp = Rails.application.credentials.dig(:test, :smtp, :amazon_ses)

      get admin_integration_health_path

      expect(page_text).to include("Set")
      [*smtp&.values, *Rails.application.credentials.dig(:test, :google)&.values].each do |secret|
        expect(response.body).not_to include(secret.to_s) if secret.to_s.size > 8
      end
    end

    it "contacts no outside service" do
      get admin_integration_health_path

      expect(WebMock).not_to have_requested(:any, /.*/)
    end
  end

  it "is in French for an admin who reads French" do
    admin = create(:user, :admin, locale: "fr")
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }

    get admin_integration_health_path

    expect(page_text).to include("État des intégrations", "Aucune tâche en échec.", "Non configuré")
  end

  it "is linked from the admin home page and the admin menu" do
    sign_in_as(:admin)

    get admin_index_path

    expect(Nokogiri::HTML(response.body).css("a[href='/admin/integration_health']").map { |a| a.text.squish })
      .to eq(["Integrations health"] * 2)
  end
end
