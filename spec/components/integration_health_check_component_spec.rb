# frozen_string_literal: true

require "rails_helper"

RSpec.describe IntegrationHealthCheckComponent, type: :component do
  include ActiveSupport::Testing::TimeHelpers

  before { travel_to(Time.zone.parse("2026-11-18 12:00")) }

  # A check as IntegrationHealth checks are: a title, a status, its facts and where it is translated.
  def render_check(level, reason, facts = {}, title: "Shopify", i18n_key: :shopify)
    check = Struct.new(:title, :status, :facts, :i18n_key)
                  .new(title, IntegrationHealth::Status.new(level:, reason:), facts, i18n_key)
    render_inline(described_class.new(check:))
  end

  {
    ok: ["Working", "text-bg-success"], warning: ["Needs a look", "text-bg-warning"],
    failing: ["Failing", "text-bg-danger"], off: ["Not configured", "text-bg-secondary"]
  }.each do |level, (name, colour)|
    it "names the #{level} level beside its colour" do
      render_check(level, :applying)

      expect(page.find("span.badge").text).to eq(name)
      expect(page.find("span.badge")[:class]).to include(colour)
    end
  end

  it "shows the check's title and the hint for the reason of its status, naming the environment" do
    render_check(:off, :credentials_missing)

    expect(page).to have_css("h4", text: "Shopify")
    expect(page).to have_text("Add api_key, password, shop_name and api_version under credentials.test.shopify.")
  end

  it "shows the check's own title, as a scheduled task is named by its key" do
    render_check(:ok, :applying, title: "dispatch_due_orders")

    expect(page).to have_css("h4", text: "dispatch_due_orders")
  end

  it "links the jobs dashboard beside a hint that sends the admin there, and not otherwise" do
    render_check(:failing, :recent_failures, i18n_key: :failed_jobs)

    expect(page).to have_text("A job failed in the last day")
    expect(page).to have_link("Open the jobs dashboard", href: "/solid_queue")

    render_check(:failing, :failed_orders)
    expect(page).to have_no_link("Open the jobs dashboard")
  end

  it "shows a setting as set or missing, a time in the app's zone, nothing recorded, and a count" do
    render_check(:ok, :applying, { credentials: true, webhook_secret: false,
                                   last_orders_paid: Time.utc(2026, 11, 18, 15, 30), last_orders_cancelled: nil,
                                   waiting: 3, api_version: "2025-07" })

    facts = page.all("dt").map(&:text).zip(page.all("dd").map(&:text)).to_h
    expect(facts).to eq("Credentials" => "Set", "Webhook secret" => "Missing",
                        "Last paid order received" => "Nov 18, 10:30 AM",
                        "Last cancelled order received" => "None recorded",
                        "Orders waiting to be applied" => "3", "Admin API version" => "2025-07")
  end

  it "says it in French" do
    I18n.with_locale(:fr) { render_check(:failing, :webhook_secret_missing, { webhook_secret: false }) }

    expect(page).to have_css("span.badge", text: "En échec")
    expect(page).to have_css("dd", text: "Manquant")
  end
end
