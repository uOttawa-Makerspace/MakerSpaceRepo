# frozen_string_literal: true

require "rails_helper"

# Model callbacks: internal yes, external no (AGENTS.md). For every model with a factory, a built record is
# created, updated (a real UPDATE of the row), touched and destroyed, and none of those steps may deliver or
# enqueue mail, enqueue a job outside INTERNAL_JOBS, or attempt an HTTP request. Time is frozen.
# spec/config/model_callbacks_spec.rb lists the callbacks themselves.
#
# Effects are measured from after the record is built, with the queues and mail cleared, so what a factory
# does while building (associations it creates, its after(:build) hooks) is not counted. The record is saved
# with save!, not the factory's create, so a factory's after(:create) hooks are not run.
module ModelCallbackSideEffects
  # Jobs a callback may enqueue: internal to the app and safe to run twice.
  INTERNAL_JOBS = {
    # Active Storage reads a new attachment's file into the blob's metadata (after commit). Running it twice
    # writes the same metadata again.
    "ActiveStorage::AnalyzeJob" => "has_one_attached / has_many_attached",
    # Active Storage deletes the file and blob of a destroyed record's attachment (dependent: :purge_later).
    # A second run finds the blob gone and does nothing.
    "ActiveStorage::PurgeJob" => "has_one_attached / has_many_attached"
  }.freeze

  # Models whose fresh record refuses to be destroyed, and why. Any other model's record must be destroyed.
  REFUSED_DESTROY = {
    "ProficientProjectSession" => "a session holds the certification it awarded and is never deleted"
  }.freeze

  # Models whose record is only created, and why.
  CREATED_ONLY = {
    "UniProgram" => "its table has no primary key, so Active Record can only insert a row; the import updates " \
                    "rows with SQL and never destroys one"
  }.freeze

  # Factories that do not build a valid record on their own, and how their record is built instead. The
  # associations are created before the measured steps.
  BUILDS = {
    # name and description are set only by its traits
    booking_status: -> { FactoryBot.build(:booking_status, :pending) },
    job_order_status: lambda {
      FactoryBot.build(:job_order_status, job_status: FactoryBot.create(:job_status), user: FactoryBot.create(:user))
    },
    job_task_quote: -> { FactoryBot.build(:job_task_quote, job_task: FactoryBot.create(:job_task)) },
    job_task_quote_option: lambda {
      quote = FactoryBot.create(:job_task_quote, job_task: FactoryBot.create(:job_task))
      FactoryBot.build(:job_task_quote_option, job_task_quote: quote)
    },
    key: -> { FactoryBot.build(:key, space: FactoryBot.create(:space)) },
    key_certification: -> { FactoryBot.build(:key_certification, user: FactoryBot.create(:user)) },
    key_request: lambda {
      FactoryBot.build(:key_request, :all_questions_answered, user: FactoryBot.create(:user),
                                     supervisor: FactoryBot.create(:user, :staff), space: FactoryBot.create(:space))
    },
    key_transaction: lambda {
      FactoryBot.build(:key_transaction, user: FactoryBot.create(:user),
                                         key: FactoryBot.create(:key, space: FactoryBot.create(:space)))
    },
    opening_hour: -> { FactoryBot.build(:opening_hour, contact_info: FactoryBot.create(:contact_info)) },
    # number and printer type are set only by its traits
    printer: -> { FactoryBot.build(:printer, :Random) },
    # the factory finds or creates the row while it builds; the record here is new
    printer_type: -> { PrinterType.new(FactoryBot.attributes_for(:printer_type, :Random)) },
    # its default program type is a random word, which the database check refuses
    program: -> { FactoryBot.build(:program, :volunteer_program) },
    quick_access_link: -> { FactoryBot.build(:quick_access_link, :root, user: FactoryBot.create(:user)) },
    staff_availability_exception: lambda {
      FactoryBot.build(:staff_availability_exception, staff_availability: FactoryBot.create(:staff_availability),
                                                      start_at: Time.current)
    },
    staff_external_unavailability: lambda {
      FactoryBot.build(:staff_external_unavailability, user: FactoryBot.create(:user, :staff),
                                                       ics_url: "https://calendar.example.com/staff.ics")
    },
    staff_needed_calendar: lambda {
      FactoryBot.build(:staff_needed_calendar, calendar_url: "https://calendar.example.com/needed.ics")
    },
    walk_in_safety_sheet: -> { FactoryBot.build(:walk_in_safety_sheet, :is_adult, user: FactoryBot.create(:user)) }
  }.freeze

  # Factories left out, and why.
  SKIPPED_FACTORIES = {
    print_order_message: "its model was removed when the print order tables were archived"
  }.freeze

  module_function

  # One factory per model: the one named after the model, else the first defined.
  def factories
    usable = FactoryBot.factories.reject { |factory| SKIPPED_FACTORIES.key?(factory.name) }
    usable.group_by(&:build_class).map { |model, candidates| main_factory(model, candidates) }
          .sort_by { |factory| factory.build_class.name }
  end

  def main_factory(model, candidates)
    candidates.find { |factory| factory.name.to_s == model.model_name.singular } || candidates.first
  end

  def job_adapters
    ([ActiveJob::Base] + ActiveJob::Base.descendants).map(&:queue_adapter).uniq.select do |adapter|
      adapter.respond_to?(:enqueued_jobs)
    end
  end

  def clear
    ActionMailer::Base.deliveries.clear
    job_adapters.each { |adapter| adapter.enqueued_jobs.clear }
    WebMock::RequestRegistry.instance.reset!
  end

  # What the step did outside the app: mail delivered, mail or other jobs enqueued, HTTP requests attempted
  # (WebMock records a request before it refuses it, so a request the app rescued still counts).
  def external_effects
    mails = ActionMailer::Base.deliveries.map { |mail| "mail delivered: #{mail.subject.inspect}" }
    requests = WebMock::RequestRegistry.instance.requested_signatures.hash.keys.map { |request| "HTTP #{request}" }
    jobs = external_jobs.map { |job| job <= ActionMailer::MailDeliveryJob ? "mail enqueued: #{job}" : "job enqueued: #{job}" }
    mails + jobs + requests
  end

  def external_jobs
    job_adapters.flat_map(&:enqueued_jobs).map { |job| job[:job] }.reject { |job| INTERNAL_JOBS.key?(job.name) }
  end

  # The record unsaved, with its associations created as the factory's create would (FactoryBot builds them
  # unsaved by default), so the save measured is this model's own.
  def build(name)
    parent_strategy = FactoryBot.use_parent_strategy
    FactoryBot.use_parent_strategy = false
    BUILDS.fetch(name, -> { FactoryBot.build(name) }).call
  ensure
    FactoryBot.use_parent_strategy = parent_strategy
  end

  # A real UPDATE of the row: a later updated_at when the model has one, else its first column written again.
  def update!(record)
    if record.has_attribute?(:updated_at)
      record.updated_at += 1.minute
    else
      record.public_send("#{(record.class.column_names - [record.class.primary_key]).first}_will_change!")
    end
    record.save!
  end
end

RSpec.describe "Model callback side effects" do
  include ActiveSupport::Testing::TimeHelpers

  around { |example| travel_to(Time.zone.local(2026, 3, 10, 12)) { example.run } }

  def without_external_effects(record, step)
    ModelCallbackSideEffects.clear
    result = yield
    effects = ModelCallbackSideEffects.external_effects
    expect(effects).to be_empty, "#{record.class.name} #{step}: callbacks may not mail, call out or enqueue an " \
                                 "external job (AGENTS.md, \"Model callbacks: internal yes, external no\").\n" \
                                 "#{effects.join("\n")}"
    result
  end

  ModelCallbackSideEffects.factories.each do |factory|
    model = factory.build_class

    it "creates, updates, touches and destroys #{model.name} without external effects", :aggregate_failures do
      record = ModelCallbackSideEffects.build(factory.name)
      without_external_effects(record, "create") { record.save! }
      next if ModelCallbackSideEffects::CREATED_ONLY.key?(model.name)

      without_external_effects(record, "update") { ModelCallbackSideEffects.update!(record) }
      without_external_effects(record, "touch") { record.touch } # rubocop:disable Rails/SkipsModelValidations -- runs the touch callbacks
      destroyed = without_external_effects(record, "destroy") { record.destroy }

      outcome = destroyed ? "succeeded" : "was refused: #{record.errors.full_messages.to_sentence}"
      expect(destroyed.present?).to eq(!ModelCallbackSideEffects::REFUSED_DESTROY.key?(model.name)),
                                    "#{model.name} destroy #{outcome} (see REFUSED_DESTROY)"
    end
  end
end
