# frozen_string_literal: true

require "rails_helper"

# What every IntegrationHealth check shares: its levels have a badge and a name, and every title, reason and fact it
# can show is translated in English and French.
RSpec.describe IntegrationHealth, type: :model do
  let(:checks) do
    [IntegrationHealth::ShopifyOrders, IntegrationHealth::HelpFiling, IntegrationHealth::CalendarChannel,
     IntegrationHealth::DesignDaySheet, IntegrationHealth::MailDelivery, IntegrationHealth::Workers,
     IntegrationHealth::FailedJobs, IntegrationHealth::RecurringTask]
  end

  # The queue tables are built in the example's transaction (see spec/jobs/failed_job_cleanup_job_spec.rb).
  before { ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") } }

  def translated?(key) = %i[en fr].all? { |locale| I18n.exists?(key, locale) }

  it "gives every level a badge and a name" do
    expect(IntegrationHealthCheckComponent::BADGE_KINDS.keys).to eq(described_class::LEVELS)
    expect(described_class::LEVELS.reject { |level| translated?("integration_health.levels.#{level}") }).to eq([])
  end

  it "lists in REASONS every reason a check's status can give, and translates each with its title" do
    checks.each do |check|
      returned = Rails.root.join("app/models/integration_health/#{check.name.demodulize.underscore}.rb").read
                      .scan(/IntegrationHealth\.(?:ok|warning|failing|off)\(:(\w+)\)/).flatten.map(&:to_sym)
      key = check.instance_method(:i18n_key).bind_call(check.allocate)

      expect(check::REASONS).to match_array(returned.uniq), check.name
      expect(check::REASONS.reject { |reason| translated?("integration_health.#{key}.#{reason}") }).to eq([])
    end
  end

  it "titles every check but a scheduled task (named by its key) in English and French" do
    (checks - [IntegrationHealth::RecurringTask]).each do |check|
      key = check.instance_method(:i18n_key).bind_call(check.allocate)
      expect(translated?("integration_health.#{key}.title")).to be(true), check.name
    end
  end

  it "links the jobs dashboard only for reasons a check gives" do
    expect(described_class::DASHBOARD_REASONS - checks.flat_map { |check| check::REASONS }).to eq([])
  end

  it "names every fact a check reads in English and French" do
    staging_mail = IntegrationHealth::MailDelivery.new(delivery_method: :smtp, smtp: nil, staging: true,
                                                       redirect_address: nil)
    built = described_class.sections.values_at(:services, :background).flatten +
            [staging_mail, IntegrationHealth::RecurringTask.all(env: "production").first]
    facts = built.flat_map { |check| check.facts.keys }.uniq

    expect(facts).to include(:smtp_credentials, :staging_redirect, :schedule, :next_renewal)
    expect(facts.reject { |fact| translated?("integration_health.facts.#{fact}") }).to eq([])
  end

  it "builds the page's sections: the services, the background checks and this environment's scheduled tasks" do
    sections = described_class.sections

    expect(sections.keys).to eq(%i[services background tasks])
    expect(sections.values.flatten.map(&:title).first(7))
      .to eq(["Shopify", "Help requests (GitHub)", "Google Calendar", "Design Day sheet", "Mail", "Workers",
              "Failed jobs"])
    expect(sections[:tasks]).to eq([])
    expect(sections.keys.reject { |section| translated?("integration_health.sections.#{section}") }).to eq([])
  end
end
