# frozen_string_literal: true

require "rails_helper"

# What the examples below read.
module SentenceErrorMessages
  BARE = "%{message}" # rubocop:disable Style/FormatStringToken -- the placeholder of an I18n full-message format

  # Sentences that still carry the field's name, and why.
  LEFT_AS_THEY_ARE = {
    # PUT /staff_dashboard/change_space, which the staff app calls, answers the full messages of the signed-in
    # user when the stored account is invalid.
    %w[User name] => "answered to the staff app",
    %w[User username] => "answered to the staff app",
    %w[User how_heard_about_us] => "answered to the staff app",
    # A refused card tap stores this message in the tap box log.
    %w[Rfid card_number] => "stored from a card reader tap"
  }.freeze

  # Listed attributes whose errors are texts the code hands over (a job order's staff member, a proposal's files), so
  # there is no message to look up here.
  TEXT_FROM_THE_CODE = [%w[JobOrder assigned_staff], %w[ProjectProposal project_files]].freeze

  # Values for the placeholders, so a message can be read. Capitals: a message that starts with one is a sentence.
  PLACEHOLDERS = { count: 5, maximum: 5, max_size: "1 MB", question_number: 1, levels: "Beginner", slot: "First",
                   filename: "File.pdf", detected_type: "text/plain", record: "records" }.freeze

  VALIDATOR_TYPES = {
    "PresenceValidator" => %i[blank], "UniquenessValidator" => %i[taken], "InclusionValidator" => %i[inclusion],
    "FormatValidator" => %i[invalid], "EmailValidator" => %i[invalid], "AcceptanceValidator" => %i[accepted],
    "AssociatedValidator" => %i[invalid], "NumericalityValidator" => %i[not_a_number greater_than_or_equal_to]
  }.freeze
end

# Rails puts the field's name in front of a model error ("%{attribute} %{message}"). A message that is a whole
# sentence must be read without it: its attribute gets `format: "%{message}"` in the locale files
# (config.active_model.i18n_customize_full_message).
# The shared defaults ("This field is required.", "Selection is not valid.") keep the field's name on purpose:
# they do not say which field is meant.
RSpec.describe "Model errors that are whole sentences" do
  include SentenceErrorMessages

  before(:all) { Rails.application.eager_load! }

  def models
    ActiveRecord::Base.descendants.select { |model| stored?(model) && own?(model) }.sort_by(&:name)
  end

  def stored?(model) = !model.abstract_class? && !model.name.nil? && model.table_exists?

  # A model of this app, not of a gem.
  def own?(model) = Object.const_source_location(model.name)&.first.to_s.start_with?(Rails.root.join("app").to_s)

  def translations(model, path)
    I18n.t("activerecord.errors.models.#{model.model_name.i18n_key}.#{path}", default: {})
  end

  def read(text) = I18n.interpolate(text, SentenceErrorMessages::PLACEHOLDERS)

  def sentence?(text) = text.match?(/\A\p{Lu}/)

  # [attribute, message] for every message of the model written for one attribute, in the current locale.
  def messages_of(model)
    by_attribute = translations(model, "attributes").to_h.except(:base).flat_map do |attribute, types|
      types.except(:format).values.flat_map { |text| text.is_a?(Hash) ? text.values : text }
           .map { |text| [attribute.to_s, read(text)] }
    end
    by_attribute + validator_messages(model)
  end

  # Messages a validator names (a key shared by several attributes) or spells out.
  def validator_messages(model)
    model.validators.flat_map do |validator|
      message = validator.options[:message]
      next [] unless message

      validator.attributes.map do |attribute|
        [attribute.to_s, message.is_a?(Symbol) ? generated(model, attribute, message) : message]
      end
    end
  end

  def generated(model, attribute, type)
    model.new.errors.generate_message(attribute.to_sym, type, **SentenceErrorMessages::PLACEHOLDERS)
  end

  def full_message(model, attribute, message)
    ActiveModel::Error.new(model.new, attribute.to_sym, message).full_message
  end

  def glued
    models.flat_map do |model|
      messages_of(model).select { |_, message| sentence?(message) }
                        .reject { |attribute, message| full_message(model, attribute, message) == message }
                        .map { |attribute, message| [model.name, attribute, message] }
    end.uniq
  end

  def unexplained
    glued.reject { |model, attribute, _| SentenceErrorMessages::LEFT_AS_THEY_ARE.key?([model, attribute]) }
  end

  %i[en fr].each do |locale|
    it "reads every sentence without the field's name in front (#{locale})" do
      I18n.with_locale(locale) do
        expect(models.sum { |model| messages_of(model).count { |_, message| sentence?(message) } }).to be > 35
        expect(unexplained.map { |found| found.join(" | ") }).to eq([])
      end
    end

    it "still shows the field's name where it was left on purpose (#{locale})" do
      I18n.with_locale(locale) do
        expect(glued.map { |model, attribute, _| [model, attribute] }.uniq).to include(*SentenceErrorMessages::LEFT_AS_THEY_ARE.keys)
      end
    end
  end

  def bare_attributes(model)
    model.lookup_ancestors.flat_map do |klass|
      translations(klass, "attributes").to_h.select { |_, keys| keys[:format] == SentenceErrorMessages::BARE }.keys
    end.uniq
  end

  # [type, message option] for each error the attribute's validators can add.
  def validator_errors(model, attribute)
    model.validators_on(attribute).flat_map do |validator|
      message = validator.options[:message]
      next [[:custom, message]] if message.is_a?(String)

      types_of(validator).map { |type| [message || type, nil] }
    end
  end

  def types_of(validator)
    name = validator.class.name.demodulize
    return length_types(validator.options) if name == "LengthValidator"

    SentenceErrorMessages::VALIDATOR_TYPES.fetch(name) { raise "list the error types of #{name}" }
  end

  def length_types(options)
    { minimum: :too_short, maximum: :too_long, is: :wrong_length }.filter_map { |key, type| type if options[key] }
  end

  # The types the model's own code adds with errors.add(:attribute, :type).
  def added_types(model, attribute)
    path = Object.const_source_location(model.name).first
    files = [path, *Dir["#{path.delete_suffix('.rb')}/**/*.rb"]]
    files.flat_map { |file| File.read(file).scan(/errors\.add\(:#{attribute}, :(\w+)/) }.flatten.map(&:to_sym)
  end

  # The texts in the locale files also hold what a validator of another attribute adds (the password's confirmation).
  def possible_messages(model, attribute)
    added = added_types(model, attribute).map { |type| [type, nil] }
    errors = (validator_errors(model, attribute) + added).map { |type, text| text || generated(model, attribute, type) }
    (errors + messages_of(model).filter_map { |name, text| text if name == attribute.to_s }).uniq
  end

  # { [model, attribute] => its messages } for every attribute that is read without its name.
  def messages_of_bare_attributes
    models.each_with_object({}) do |model, found|
      bare_attributes(model).each do |attribute|
        found[[model.name, attribute.to_s]] = possible_messages(model, attribute)
      end
    end
  end

  %i[en fr].each do |locale|
    it "puts no fragment under an attribute that is read without its name (#{locale})" do
      I18n.with_locale(locale) do
        found = messages_of_bare_attributes

        expect(found.select { |_, messages| messages.empty? }.keys).to match_array(SentenceErrorMessages::TEXT_FROM_THE_CODE)
        expect(found.transform_values { |messages| messages.reject { |text| sentence?(text) } }.compact_blank).to eq({})
      end
    end
  end
end
