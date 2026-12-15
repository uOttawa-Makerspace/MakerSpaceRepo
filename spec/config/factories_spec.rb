# frozen_string_literal: true

require "rails_helper"

# Every factory builds a valid record and creates it with no traits and no attributes given, so a spec can
# start from create(:model) and change only what it is about. Each factory runs in its own transaction that is
# rolled back. Time is frozen so date and time defaults are the same on every run.
RSpec.describe "Factories" do
  include ActiveSupport::Testing::TimeHelpers

  around { |example| travel_to(Time.zone.local(2026, 3, 10, 12)) { example.run } }

  # Job order history still checks its status and user ids rather than the records, so a row built with parents that
  # are not saved yet is not valid; its factory is built with the parents created, as create would.
  def built_with_created_parents?(factory) = factory.name == :job_order_status

  # Why the factory's built record is not valid (nil when it is), read inside a transaction that is rolled back.
  def build_problem(factory)
    problem = nil
    ActiveRecord::Base.transaction(requires_new: true) do
      errors = built(factory).tap(&:validate).errors
      problem = errors.full_messages.to_sentence if errors.any?
      raise ActiveRecord::Rollback
    end
    problem
  rescue StandardError => e
    "#{e.message} (#{e.class})"
  end

  def built(factory)
    return build_with_created_associations(factory) if built_with_created_parents?(factory)

    FactoryBot.build(factory.name)
  end

  def build_with_created_associations(factory)
    parent_strategy = FactoryBot.use_parent_strategy
    FactoryBot.use_parent_strategy = false
    FactoryBot.build(factory.name)
  ensure
    FactoryBot.use_parent_strategy = parent_strategy
  end

  it "finds the factories it checks" do
    expect(FactoryBot.factories.count).to be > 100
  end

  it "builds a valid record from every factory" do
    invalid = FactoryBot.factories.filter_map do |factory|
      problem = build_problem(factory)
      "#{factory.name}: #{problem}" if problem
    end

    expect(invalid).to be_empty, "These factories do not build a valid record:\n#{invalid.join("\n")}"
  end

  it "creates a record from every factory" do
    FactoryBot.lint(FactoryBot.factories, strategy: :create)
  end
end
