# frozen_string_literal: true

require "rails_helper"

# Model callbacks: internal yes, external no (AGENTS.md). Every Active Record callback whose code is under app/
# is listed in spec/config/model_callbacks.yml with what it does, so a new one shows up in review. Callbacks
# that Rails, Active Storage, Action Text, Action Mailbox or Solid Queue add (associations, attachments, the
# gems' own models) have their code outside app/ and are not listed.
#
# A callback on a parent class is listed once, on the class that declares it; an STI subclass inherits the same
# callback and is not listed again. A concern's callback is listed on each model that includes it, because each
# model declares its own.
module ModelCallbacks
  LIST = Rails.root.join("spec/config/model_callbacks.yml")
  APP = Rails.root.join("app/").to_s.freeze
  EVENTS = %i[validation save create update destroy commit rollback initialize find touch].freeze
  CATEGORIES = %w[normalise refuse_delete internal_record touch counter broadcast internal_job].freeze

  RULE = <<~TEXT.freeze
    Model callbacks may only do work inside the app (AGENTS.md, "Model callbacks: internal yes, external no").
    Categories: #{CATEGORIES.join(', ')} (see the top of spec/config/model_callbacks.yml).
    Mail to people, Shopify, Google, payments and any other HTTP call are not allowed in a callback: they fire
    from backfills, rehearsals and the console too. Call them from the controller, job, webhook or rake task
    that owns the operation, after its transaction commits.
    To add an internal callback, add its line to spec/config/model_callbacks.yml with its category.
  TEXT

  module_function

  def listed
    YAML.load_file(LIST)
  end

  # Every callback each model declares itself (not inherited), as [entry, location of its code]. The location is
  # nil when the code cannot be found: a symbol naming no method, a proc without a source, an object without the
  # callback method.
  def declared
    Rails.application.eager_load!
    ActiveRecord::Base.descendants.select(&:name).flat_map { |model| declared_by(model) }
  end

  def declared_by(model)
    EVENTS.flat_map do |event|
      model.__callbacks.fetch(event, []).filter_map do |callback|
        next if inherited?(model, event, callback)

        [entry(model, event, callback), source(model, callback)]
      end
    end
  end

  # Every callback declared under app/, as model, kind, event and method.
  def found(callbacks = declared)
    callbacks.filter_map { |entry, location| entry if in_app?(location) }
  end

  def unknown_sources(callbacks = declared)
    callbacks.filter_map { |entry, location| entry if location.nil? }
  end

  def entry(model, event, callback)
    { "model" => model.name, "kind" => callback.kind.to_s, "event" => event.to_s, "method" => label(callback.filter),
      "conditions" => conditions(callback) }
  end

  # The if: and unless: conditions the app gave the callback. Those Rails adds itself (for on: :create, and the
  # one on every after_* callback) are left out: on: names the step the side-effects spec takes anyway.
  def conditions(callback)
    { "if" => callback.instance_variable_get(:@if), "unless" => callback.instance_variable_get(:@unless) }
      .flat_map { |key, list| list.select { |condition| app_condition?(condition) }.map { |c| "#{key} #{label(c)}" } }
  end

  def app_condition?(condition)
    condition.is_a?(Symbol) || condition.is_a?(String) || (condition.is_a?(Proc) && in_app?(condition.source_location))
  end

  # What identifies a callback: model, kind, event and method.
  def identity(entry)
    entry.slice("model", "kind", "event", "method")
  end

  # A subclass's chain holds the same callback objects as its parent's for what it inherits.
  def inherited?(model, event, callback)
    parent = model.superclass
    parent.respond_to?(:__callbacks) && parent.__callbacks.fetch(event, []).any? { |own| own.equal?(callback) }
  end

  def in_app?(location)
    location.present? && location.first.start_with?(APP)
  end

  # Where the callback's code is: the named method, the block, or the callback object's before_save (etc.) method.
  def source(model, callback)
    filter = callback.filter
    case filter
    when Symbol then method_source(model, filter)
    when Proc then filter.source_location
    else object_source(filter, "#{callback.kind}_#{callback.name}")
    end
  end

  def method_source(model, name)
    model.instance_method(name).source_location if model.method_defined?(name) || model.private_method_defined?(name)
  end

  def object_source(filter, name)
    filter.method(name).source_location if filter.respond_to?(name)
  end

  def label(filter)
    case filter
    when Symbol, String then filter.to_s
    when Proc then "block"
    when Module then filter.name
    else filter.class.name
    end
  end

  # The entries of `entries` that `others` does not have, counting repeats.
  def beyond(entries, others)
    counts = others.tally
    entries.tally.flat_map { |entry, count| [entry] * [count - counts.fetch(entry, 0), 0].max }
  end

  def yaml_line(entry, category = "?")
    "- { #{identity(entry).merge('category' => category).map { |key, value| "#{key}: #{value}" }.join(', ')} }"
  end
end

RSpec.describe "Model callbacks" do
  let(:listed) { ModelCallbacks.listed }
  let(:declared) { ModelCallbacks.declared }
  let(:found) { ModelCallbacks.found(declared) }

  it "finds the code of every callback" do
    unknown = ModelCallbacks.unknown_sources(declared)

    expect(unknown).to be_empty, <<~MESSAGE
      Unknown source: the code of these callbacks cannot be found, so this spec cannot tell whether they are
      the app's. Name a method that exists, or use a block:
      #{unknown.map { |entry| ModelCallbacks.yaml_line(entry) }.join("\n")}
    MESSAGE
  end

  it "lists every callback under app/" do
    unlisted = ModelCallbacks.beyond(found.map { |entry| ModelCallbacks.identity(entry) },
                                     listed.map { |entry| ModelCallbacks.identity(entry) })

    expect(unlisted).to be_empty, <<~MESSAGE
      #{ModelCallbacks::RULE}
      Not listed:
      #{unlisted.map { |entry| ModelCallbacks.yaml_line(entry) }.join("\n")}
    MESSAGE
  end

  it "lists no callback that no longer exists" do
    stale = ModelCallbacks.beyond(listed.map { |entry| ModelCallbacks.identity(entry) },
                                  found.map { |entry| ModelCallbacks.identity(entry) })

    expect(stale).to be_empty, <<~MESSAGE
      These callbacks are listed in spec/config/model_callbacks.yml but no longer exist; remove their lines:
      #{stale.map { |entry| ModelCallbacks.yaml_line(entry) }.join("\n")}
    MESSAGE
  end

  # conditions reads Rails' private @if/@unless: if a Rails upgrade changes them, this fails instead of the check
  # below passing with nothing to check.
  it "reads the conditions of a callback that has one" do
    coupon = found.find { |entry| entry["model"] == "CouponCode" && entry["method"] == "refuse_deletion_once_claimed" }

    expect(coupon["conditions"]).to eq(["unless destroyed_by_association"])
  end

  it "says, for every conditional callback, whether the side-effects spec takes it" do
    covered = listed.select { |entry| entry["covered_by"].present? }.map { |entry| ModelCallbacks.identity(entry) }
    uncovered = found.select { |entry| entry["conditions"].any? }
                     .reject { |entry| covered.include?(ModelCallbacks.identity(entry)) }

    expect(uncovered).to be_empty, <<~MESSAGE
      These callbacks run only under a condition, and spec/config/model_callback_side_effects_spec.rb runs only
      create, update (updated_at), touch and destroy. Add covered_by to each line in spec/config/model_callbacks.yml:
      which step meets the condition, or why none does.
      #{uncovered.map { |entry| "#{ModelCallbacks.yaml_line(entry)} (#{entry['conditions'].join(', ')})" }.join("\n")}
    MESSAGE
  end

  it "gives every listed callback a known category" do
    unknown = listed.reject { |entry| ModelCallbacks::CATEGORIES.include?(entry["category"]) }

    lines = unknown.map { |entry| ModelCallbacks.yaml_line(entry, entry["category"]) }
    expect(unknown).to be_empty, "Unknown categories (use one of #{ModelCallbacks::CATEGORIES.join(', ')}):\n" \
                                 "#{lines.join("\n")}"
  end
end
