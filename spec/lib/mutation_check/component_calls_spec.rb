# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/mutation_check/component_calls")

# A mutant of a component's call method has to be the code that renders.
RSpec.describe MutationCheck::ComponentCalls do
  include ViewComponent::TestHelpers

  before do
    stub_const("GreetingComponent", Class.new(ViewComponent::Base) { def call = "before".html_safe })
    stub_const("LoudGreetingComponent", Class.new(GreetingComponent))
    [ GreetingComponent, LoudGreetingComponent ].each { |component| render_inline(component.new) }
    GreetingComponent.define_method(:call) { "after".html_safe }
  end

  def rendered(component)
    render_inline(component.new).to_html
  end

  it "renders the method as it is now, also in a component that inherits it" do
    expect(rendered(GreetingComponent)).to eq("before")

    described_class.recompile("GreetingComponent#call")

    expect([ rendered(GreetingComponent), rendered(LoudGreetingComponent) ]).to eq(%w[after after])
  end

  it "leaves other subjects alone" do
    [ "GreetingComponent#initialize", "GreetingComponent.call", "User#call", "NoSuchComponent#call" ]
      .each { |subject| described_class.recompile(subject) }

    expect(rendered(GreetingComponent)).to eq("before")
  end
end
