# frozen_string_literal: true

require "rails_helper"

RSpec.describe "config/mutant_hooks.rb" do
  # committed rows, like the examples mutant runs against a leaking mutation
  self.use_transactional_tests = false

  let(:mutation) { Struct.new(:identification).new("evil:Example#method:1:abc") }
  let(:registry) do
    Class.new do
      attr_reader :blocks

      def initialize = @blocks = Hash.new { |h, k| h[k] = [] }
      def hooks = self
      def register(name, &block) = @blocks[name] << block
    end.new
  end

  let(:log) { Rails.root.join("tmp/mutant_hooks_spec_#{Process.pid}.log") }

  before { stub_const("ENV", ENV.to_h.merge("MUTANT_CLEARED_ROWS_LOG" => log.to_s)) }
  after { FileUtils.rm_f(log) }

  before { registry.instance_eval(Rails.root.join("config/mutant_hooks.rb").read, "config/mutant_hooks.rb") }

  def run_hook = registry.blocks.fetch(:mutation_insert_pre).each { |hook| hook.call(mutation:) }

  it "removes committed rows an earlier mutation left, keeps seeded tables and logs the mutation" do
    seeded = OrderStatus.count
    User.create!(FactoryBot.attributes_for(:user))
    begin
      run_hook
      expect(log.read).to match(/earlier run left .* found before evil:Example#method:1:abc: .*users \(1\)/)
      expect(User.count).to eq(0)
      expect(OrderStatus.count).to eq(seeded)
    ensure
      User.delete_all
    end
  end

  it "stays silent on a clean database" do
    run_hook
    expect(log).not_to exist
  end

  it "compiles a view component again once a mutant of its call method is in" do
    stub_const("GreetingComponent", Class.new(ViewComponent::Base) { def call = "before".html_safe })
    render = -> { ApplicationController.render(GreetingComponent.new, layout: false) }
    expect(render.call).to eq("before")

    subject = Struct.new(:expression).new(Struct.new(:syntax).new("GreetingComponent#call"))
    mutated = Struct.new(:identification, :subject).new("evil:GreetingComponent#call:2:def", subject)
    registry.blocks.fetch(:mutation_insert_pre).each { |hook| hook.call(mutation: mutated) }
    GreetingComponent.define_method(:call) { "after".html_safe }
    registry.blocks[:mutation_insert_post].each { |hook| hook.call(mutation: mutated) }

    expect(render.call).to eq("after")
  end

  it "refuses a database whose name is not a test database" do
    pool = ActiveRecord::Base.connection_pool
    allow(pool.db_config).to receive(:database).and_return("makerspacerepo_production")
    expect { run_hook }.to raise_error(/not a test database/)
  end
end
