# frozen_string_literal: true

require "rails_helper"

# Model callbacks: internal yes, external no (AGENTS.md). For every model under app/models a record is built
# (from its factory, or in ModelCallbackBuilds or ModelCallbackFactoryFixes), then created, updated (updated_at
# moved, a real UPDATE of the row), touched and destroyed, and none of those steps may deliver or enqueue mail,
# enqueue a job outside INTERNAL_JOBS, or attempt an HTTP request. Time is frozen. Only those four steps run:
# a callback whose condition the steps do not meet is not run (spec/config/model_callbacks.yml says, for each
# conditional callback, whether these steps take it). spec/config/model_callbacks_spec.rb lists the callbacks.
#
# Effects are measured from after the record is built, with the queues and mail cleared, so what a factory
# does while building (associations it creates, its after(:build) hooks) is not counted. The record is saved
# with save!, not the factory's create, so a factory's after(:create) hooks are not run.

# How a record is built for the models that have no factory. Associations are created before the measured steps.
module ModelCallbackBuilds
  def self.create(...) = FactoryBot.create(...)

  WITHOUT_FACTORY = {
    "AnnouncementDismiss" => -> { AnnouncementDismiss.new(user: create(:user), announcement: create(:announcement)) },
    "ApiIdempotencyKey" => lambda {
      ApiIdempotencyKey.new(user: create(:user), key: "key-1", request_digest: "digest", response_status: 200,
                            response_body: {})
    },
    "ApiRefreshToken" => lambda {
      ApiRefreshToken.new(user: create(:user), token_digest: "digest", family_id: SecureRandom.uuid,
                          expires_at: 1.day.from_now, family_expires_at: 30.days.from_now)
    },
    "CcMoneyClaimEmailResend" => lambda {
      CcMoneyClaimEmailResend.new(cc_money: create(:cc_money), admin: create(:user, :admin), email: "claim@example.com")
    },
    "CcMoneyEmailCorrection" => lambda {
      CcMoneyEmailCorrection.new(cc_money: create(:cc_money), admin: create(:user, :admin),
                                 new_email: "new@example.com")
    },
    "ChatMessage" => -> { ChatMessage.new(job_order: create(:job_order), sender: create(:user), message: "Hello") },
    "CounterRecountCorrection" => lambda {
      CounterRecountCorrection.new(table_name: "repositories", column_name: "like", row_id: 1, new_value: 0,
                                   run_at: Time.current)
    },
    "GoogleCalendar::PendingChange" => lambda {
      GoogleCalendar::PendingChange.new(action: GoogleCalendar::PendingChange::PUSH, event_id: create(:event).id)
    },
    "GoogleCalendarChannel" => lambda {
      GoogleCalendarChannel.new(channel_id: "channel", resource_id: "resource", expires_at: 1.day.from_now)
    },
    "Help" => lambda {
      Help.new(name: "Test person", email: "help@example.com", subject: "A question about printing",
               comments: "Some text", source: Help::HELP_PAGE)
    },
    "JobOptionsType" => -> { JobOptionsType.new(job_option: create(:job_option), job_type: create(:job_type)) },
    "JobOrderMessage" => -> { JobOrderMessage.new(name: "message", message: "Some text") },
    "JobTypeExtra" => -> { JobTypeExtra.new(name: "Extra") },
    "KioskSignEvent" => lambda {
      KioskSignEvent.new(actor: create(:user, :staff), visitor: create(:user), space: create(:space), action: "sign_in")
    },
    "LockerOption" => -> { LockerOption.new(name: LockerOption::LOCKERS_ENABLED, value: "true") },
    "Membership::DuplicateClosure" => lambda {
      Membership::DuplicateClosure.new(membership: create(:membership), kept_membership: create(:membership),
                                       previous_status: "paid", previous_updated_at: Time.current,
                                       marked_updated_at: Time.current)
    },
    "PaymentCheckout" => -> { PaymentCheckout.new(reference: create(:locker_rental), provider: "shopify") },
    "PaymentLedgerEntry" => lambda {
      PaymentLedgerEntry.new(provider: "shopify", provider_ref: "order-1", kind: "payment", amount: 10)
    },
    "ProcessedOrder" => lambda {
      ProcessedOrder.new(provider: "shopify", provider_ref: "order-1", topic: "orders/paid", payload: {})
    },
    "RateLimitCounter" => -> { RateLimitCounter.new(key: "counter", count: 1, expires_at: 1.minute.from_now) },
    "RecurringBooking" => -> { RecurringBooking.new },
    "Shift" => lambda {
      Shift.new(space_id: create(:space).id, start_datetime: Time.current, end_datetime: 1.hour.from_now)
    },
    "SpaceManagerJoin" => -> { SpaceManagerJoin.new(user: create(:user, :admin), space: create(:space)) },
    "SubSpaceBooking::StatusCheck::Settlement" => lambda {
      booking = create(:sub_space_booking)
      SubSpaceBooking::StatusCheck::Settlement.new(sub_space_booking_id: booking.id, old_status: "pending",
                                                   new_status: "approved", settled_at: Time.current)
    },
    "TapBoxLog" => -> { TapBoxLog.new(event_type: TapBoxLog::INFO, message: "Some text") },
    "Team" => -> { Team.new(name: "Team") },
    "TeamMembership" => lambda {
      TeamMembership.new(user: create(:user), team: Team.create!(name: "Team"), role: :regular_member)
    },
    "UoengProfile" => -> { UoengProfile.new(user: create(:user), checked_at: Time.current, source: "email") },
    "UserBookingApproval" => -> { UserBookingApproval.new(user: create(:user), identity: "Other") }
  }.freeze
end

# How a record is built for the models whose factory does not build a valid record on its own.
module ModelCallbackFactoryFixes
  def self.create(...) = FactoryBot.create(...)

  BUILDS = {
    # name and description are set only by its traits
    "BookingStatus" => -> { FactoryBot.build(:booking_status, :pending) },
    "JobOrderStatus" => lambda {
      FactoryBot.build(:job_order_status, job_status: create(:job_status), user: create(:user))
    },
    "JobTaskQuote" => -> { FactoryBot.build(:job_task_quote, job_task: create(:job_task)) },
    "JobTaskQuoteOption" => lambda {
      FactoryBot.build(:job_task_quote_option, job_task_quote: create(:job_task_quote, job_task: create(:job_task)))
    },
    "Key" => -> { FactoryBot.build(:key, space: create(:space)) },
    "KeyCertification" => -> { FactoryBot.build(:key_certification, user: create(:user)) },
    "KeyRequest" => lambda {
      FactoryBot.build(:key_request, :all_questions_answered, user: create(:user), supervisor: create(:user, :staff),
                                                              space: create(:space))
    },
    "KeyTransaction" => lambda {
      FactoryBot.build(:key_transaction, user: create(:user), key: create(:key, space: create(:space)))
    },
    "OpeningHour" => -> { FactoryBot.build(:opening_hour, contact_info: create(:contact_info)) },
    # number and printer type are set only by its traits
    "Printer" => -> { FactoryBot.build(:printer, :Random) },
    # the factory finds or creates the row while it builds; the record here is new
    "PrinterType" => -> { PrinterType.new(FactoryBot.attributes_for(:printer_type, :Random)) },
    # its default program type is a random word, which the database check refuses
    "Program" => -> { FactoryBot.build(:program, :volunteer_program) },
    "QuickAccessLink" => -> { FactoryBot.build(:quick_access_link, :root, user: create(:user)) },
    "StaffAvailabilityException" => lambda {
      FactoryBot.build(:staff_availability_exception, staff_availability: create(:staff_availability),
                                                      start_at: Time.current)
    },
    "StaffExternalUnavailability" => lambda {
      FactoryBot.build(:staff_external_unavailability, user: create(:user, :staff),
                                                       ics_url: "https://calendar.example.com/staff.ics")
    },
    "StaffNeededCalendar" => lambda {
      FactoryBot.build(:staff_needed_calendar, calendar_url: "https://calendar.example.com/needed.ics")
    },
    "WalkInSafetySheet" => -> { FactoryBot.build(:walk_in_safety_sheet, :is_adult, user: create(:user)) }
  }.freeze
end

module ModelCallbackSideEffects
  APP = Rails.root.join("app/").to_s.freeze

  BUILDS = ModelCallbackBuilds::WITHOUT_FACTORY.merge(ModelCallbackFactoryFixes::BUILDS).freeze

  # Jobs a callback may enqueue: internal to the app and safe to run twice.
  INTERNAL_JOBS = {
    # Active Storage reads a new attachment's file into the blob's metadata (after commit). Running it twice
    # writes the same metadata again.
    "ActiveStorage::AnalyzeJob" => "has_one_attached / has_many_attached",
    # Active Storage deletes the file and blob of a destroyed record's attachment (dependent: :purge_later).
    # A second run finds the blob gone and does nothing.
    "ActiveStorage::PurgeJob" => "has_one_attached / has_many_attached"
  }.freeze

  # Models left out, and why.
  SKIPPED_MODELS = {
    "WalkInSafetySheetSupervisor" => "its table does not exist and nothing uses the model"
  }.freeze

  # Models whose fresh record refuses to be destroyed, and why. Any other model's record must be destroyed.
  REFUSED_DESTROY = {
    "ProficientProjectSession" => "a session holds the certification it awarded and is never deleted"
  }.freeze

  # Models whose record is only created, and why.
  CREATED_ONLY = {
    "UniProgram" => "no primary key, so Active Record can only insert a row; the import updates rows with SQL",
    "JobOptionsType" => "a join table with no primary key, so Active Record can only insert a row",
    "CcMoneyClaimEmailResend" => "an audit row, read-only once saved",
    "CcMoneyEmailCorrection" => "an audit row, read-only once saved",
    "CounterRecountCorrection" => "an audit row, read-only once saved",
    "KioskSignEvent" => "an audit row, read-only once saved",
    "PaymentLedgerEntry" => "a ledger row, read-only once saved"
  }.freeze


  # Factories left out, and why.
  SKIPPED_FACTORIES = {
    print_order_message: "its model was removed when the print order tables were archived"
  }.freeze

  module_function

  # Every model whose class is defined under app/.
  def app_models
    Rails.application.eager_load!
    ActiveRecord::Base.descendants.select { |model| app_model?(model) }.sort_by(&:name)
  end

  def app_model?(model)
    return false if model.name.blank? || model.abstract_class?

    Object.const_source_location(model.name)&.first.to_s.start_with?(APP)
  end

  # The models the steps run on.
  def exercised_models
    app_models.reject { |model| SKIPPED_MODELS.key?(model.name) }
  end

  # Models with no factory, no build and no entry in SKIPPED_MODELS.
  def unbuildable_models
    exercised_models.reject { |model| BUILDS.key?(model.name) || factories.key?(model) }
  end

  # One factory per model: the one named after the model, else the first defined.
  def factories
    @factories ||= FactoryBot.factories.reject { |factory| SKIPPED_FACTORIES.key?(factory.name) }
                             .group_by(&:build_class)
                             .to_h { |model, candidates| [model, main_factory(model, candidates)] }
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
  def build(model)
    parent_strategy = FactoryBot.use_parent_strategy
    FactoryBot.use_parent_strategy = false
    BUILDS.fetch(model.name) { -> { FactoryBot.build(factories.fetch(model).name) } }.call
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

  it "builds a record of every model, or names why the model is skipped" do
    names = ModelCallbackSideEffects.unbuildable_models.map(&:name)
    expect(names).to be_empty, "Give #{names.to_sentence} a factory, an entry in ModelCallbackBuilds, or an entry in " \
                               "SKIPPED_MODELS with the reason."
  end

  it "skips no model that is gone and no model with a listed callback" do
    names = ModelCallbackSideEffects.app_models.map(&:name)
    listed = YAML.load_file(Rails.root.join("spec/config/model_callbacks.yml")).map { |entry| entry["model"] }

    not_fully_run = ModelCallbackSideEffects::SKIPPED_MODELS.keys + ModelCallbackSideEffects::CREATED_ONLY.keys

    expect(ModelCallbackSideEffects::SKIPPED_MODELS.keys - names).to be_empty
    expect(listed & not_fully_run).to be_empty, "A model with a listed callback must be created, updated, touched " \
                                                "and destroyed here: #{(listed & not_fully_run).to_sentence}"
  end

  it "reports a delivered mail, an enqueued mail, an enqueued job and an HTTP request" do
    user = create(:user)
    ModelCallbackSideEffects.clear
    MsrMailer.confirm_password_change(user).deliver_now
    MsrMailer.confirm_password_change(user).deliver_later
    FailedJobCleanupJob.perform_later
    expect { Net::HTTP.get(URI("https://control.example.com/")) }.to raise_error(WebMock::NetConnectNotAllowedError)

    effects = ModelCallbackSideEffects.external_effects
    expect(effects).to include(a_string_starting_with("mail delivered:"), "mail enqueued: ApplicationMailDeliveryJob",
                               "job enqueued: FailedJobCleanupJob", a_string_starting_with("HTTP GET https://control.example.com/"))
  end

  ModelCallbackSideEffects.exercised_models.each do |model|
    it "creates, updates, touches and destroys #{model.name} without external effects", :aggregate_failures do
      record = ModelCallbackSideEffects.build(model)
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
