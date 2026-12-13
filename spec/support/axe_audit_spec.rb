# frozen_string_literal: true

require "rails_helper"

# The Axe run configuration is built without a browser, so these pin which
# rules an audit asks for.
RSpec.describe AxeAudit do
  def options(run) = run.instance_variable_get(:@options).to_h

  def disabled_rules(run) = options(run)[:rules].select { |_, v| v[:enabled] == false }.keys.map(&:to_s)

  it "leaves the colour rules out of a default audit" do
    expect(disabled_rules(described_class.build_run)).to include(*AxeAudit::COLOUR_RULES)
  end

  it "leaves the colour rules out when other rules are skipped" do
    run = described_class.build_run(skip: AxeAudit::DOCUMENT_RULES)
    expect(disabled_rules(run)).to include(*AxeAudit::COLOUR_RULES, *AxeAudit::DOCUMENT_RULES)
  end

  it "still runs a colour rule that is asked for with only:" do
    opts = options(described_class.build_run(only: %w[color-contrast]))
    expect(opts[:runOnly]).to eq(type: :rule, values: %w[color-contrast])
    expect(opts).not_to have_key(:rules)
  end
end
