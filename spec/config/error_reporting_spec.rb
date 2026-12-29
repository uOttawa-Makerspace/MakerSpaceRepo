# frozen_string_literal: true

require "rails_helper"

# config/initializers/error_reporting.rb subscribes in to_prepare, which a development code reload runs again.
RSpec.describe "Error reporting subscriptions" do
  def subscriber_classes = Rails.error.instance_variable_get(:@subscribers).map(&:class)

  it "subscribes exactly one of each subscriber, also after the prepare callbacks run again (a reload)" do
    expected = [ErrorReporting::AirbrakeSubscriber, ErrorReporting::RecordedErrorSubscriber]
    expect(subscriber_classes.tally.slice(*expected)).to eq(expected.index_with(1))
    Rails.application.reloader.prepare!
    expect(subscriber_classes.tally.slice(*expected)).to eq(expected.index_with(1))
  end

  it "adds the Airbrake reference filter once when Airbrake is configured" do
    allow(Airbrake).to receive(:configured?).and_return(true)
    allow(Airbrake).to receive(:delete_filter)
    allow(Airbrake).to receive(:add_filter)
    Rails.application.reloader.prepare!
    expect(Airbrake).to have_received(:delete_filter).with(ErrorReporting::AirbrakeRequestReferenceFilter).ordered
    expect(Airbrake).to have_received(:add_filter).with(an_instance_of(ErrorReporting::AirbrakeRequestReferenceFilter)).once.ordered
  end
end

RSpec.describe ErrorReporting::AirbrakeSubscriber do
  let(:error) { RuntimeError.new("boom") }

  context "when Airbrake is configured" do
    before { allow(Airbrake).to receive(:configured?).and_return(true) }

    it "turns Rails.error.report into an Airbrake.notify with the context" do
      expect(Airbrake).to receive(:notify).with(error, hash_including(blob_id: 5, handled: true, severity: :warning))
      Rails.error.report(error, handled: true, severity: :warning, context: { blob_id: 5 })
    end

    # Airbrake's Rack middleware catches the unhandled request error the Executor
    # also reports, and its ActiveJob rescue_from(Exception) notifies the unhandled job
    # error that the reloader wrap (application.active_support) also reports.
    %w[application.action_dispatch application.active_support].each do |source|
      it "skips the unhandled #{source} report (Airbrake already has it)" do
        expect(Airbrake).not_to receive(:notify)
        Rails.error.report(error, handled: false, source: source)
      end
    end

    # retry_on/discard_on (report: true) rescue the error before Airbrake's
    # job-level handler runs, so nothing else reports it.
    it "forwards application.active_job reports (retry_on/discard_on with report: true)" do
      expect(Airbrake).to receive(:notify).with(error, hash_including(handled: true, rails_source: "application.active_job"))
      Rails.error.report(error, handled: true, source: "application.active_job")
    end

    it "forwards unhandled errors from other sources" do
      expect(Airbrake).to receive(:notify).with(error, hash_including(handled: false))
      Rails.error.report(error, handled: false, source: "application.some_thread")
    end

    it "keeps the caller's context[:source] and puts the Rails source under :rails_source" do
      expect(Airbrake).to receive(:notify).with(error, hash_including(source: "api_v1", rails_source: "application.x"))
      Rails.error.report(error, handled: true, source: "application.x", context: { source: "api_v1" })
    end

    it "sends the running controller by name, and keeps the names a caller gives itself" do
      expect(Airbrake).to receive(:notify)
        .with(error, hash_including(controller: "users", action: "cancel", job: "HelpFilingJob"))
      Rails.error.report(error, handled: true,
                                context: { controller: UsersController.new, action: "cancel", job: "HelpFilingJob" })
    end

    it "puts the request id and reference of the context on the notice context" do
      notice = Struct.new(:context).new({})
      notice.define_singleton_method(:[]) { |key| context if key == :context }
      allow(Airbrake).to receive(:notify).with(error, anything).and_yield(notice)
      Rails.error.report(error, handled: true, context: { request_id: "abc-123", reference: "abc", other: 1 })
      expect(notice.context).to eq(request_id: "abc-123", reference: "abc")
    end

    it "never raises into the caller, and says why in the log" do
      allow(Airbrake).to receive(:notify).and_raise(Timeout::Error, "slow")
      allow(Rails.logger).to receive(:warn)
      expect { Rails.error.report(error, handled: true) }.not_to raise_error
      message = "ErrorReporting::AirbrakeSubscriber failed: Timeout::Error: slow"
      expect(Rails.logger).to have_received(:warn).with(message)
    end

    it "forwards a handled report of a source it leaves out when unhandled" do
      expect(Airbrake).to receive(:notify).with(error, hash_including(handled: true))
      Rails.error.report(error, handled: true, source: "application.active_support")
    end

    it "forwards a report that names no source" do
      expect(Airbrake).to receive(:notify).with(error, hash_including(rails_source: nil))
      described_class.new.report(error, handled: false, severity: :error, context: {})
    end
  end

  it "does nothing when Airbrake is not configured" do
    allow(Airbrake).to receive(:configured?).and_return(false)
    expect(Airbrake).not_to receive(:notify)
    Rails.error.report(error, handled: true)
  end
end

RSpec.describe ErrorReporting::AirbrakeRequestReferenceFilter do
  let(:notice) { Struct.new(:stash, :context).new(stash, {}).tap { |n| n.define_singleton_method(:[]) { |k| context if k == :context } } }

  context "with a request" do
    let(:stash) { { rack_request: double("request", request_id: "3f2a9c1e-7b64") } }

    it "puts the request id and reference on the notice context" do
      described_class.new.call(notice)
      expect(notice.context).to eq(request_id: "3f2a9c1e-7b64", reference: "3f2a9c1e")
    end
  end

  context "without a request" do
    let(:stash) { {} }

    it "leaves the context alone" do
      described_class.new.call(notice)
      expect(notice.context).to eq({})
    end
  end
end

RSpec.describe ErrorReporting::RecordedErrorSubscriber do
  let(:error) { RuntimeError.new("boom") }
  let(:request) do
    ActionDispatch::Request.new(Rack::MockRequest.env_for("/things")).tap { |r| r.request_id = "3f2a9c1e-7b64" }
  end
  let(:controller) { double("controller", request: request, controller_path: "things", action_name: "index") }
  let(:subscriber) { described_class.new }

  def report(handled:, context:, source: "application")
    subscriber.report(error, handled: handled, severity: :error, context: context, source: source)
  end


  it "records a handled report of a request that carries a reference (report_unexpected)" do
    expect { report(handled: true, context: { controller: controller, reference: "3f2a9c1e" }) }
      .to change(RecordedError, :count).by(1)
  end

  it "records the unhandled request error the Executor reports" do
    expect { report(handled: false, context: { controller: controller }, source: ErrorReporting::UNHANDLED_REQUEST_SOURCE) }
      .to change(RecordedError, :count).by(1)
  end

  it "records nothing for a handled report without a reference, another source, or no request (a job)" do
    expect do
      report(handled: true, context: { controller: controller })
      report(handled: false, context: { controller: controller }, source: "application.active_support")
      report(handled: true, context: { reference: "3f2a9c1e", job: double("job") })
    end.not_to change(RecordedError, :count)
  end

  it "logs a failure at warn, without raising or reporting it again" do
    allow(RecordedError).to receive(:record!).and_raise(ActiveRecord::StatementInvalid, "no table")
    allow(Rails.logger).to receive(:warn)
    expect(Rails.error).not_to receive(:report)
    expect { report(handled: true, context: { controller: controller, reference: "3f2a9c1e" }) }.not_to raise_error
    expect(Rails.logger).to have_received(:warn)
      .with("ErrorReporting::RecordedErrorSubscriber failed: ActiveRecord::StatementInvalid: no table")
  end

  it "leaves an open transaction usable when the write fails" do
    allow(RecordedError).to receive(:short_message).and_return(nil) # NOT NULL message: the INSERT fails
    ActiveRecord::Base.transaction do
      report(handled: true, context: { controller: controller, reference: "3f2a9c1e" })
      expect(User.count).to be_a(Integer)
    end
    expect(RecordedError.count).to eq(0)
  end
end

# Solid Queue runs a job as its pool does: the claimed row's perform inside the app executor. Airbrake's Active Job
# hook and our subscriber both see what comes out of it; each failure reaches Airbrake once.
RSpec.describe "Reporting a job that fails under Solid Queue",
  mutant_expression: ["ErrorReporting::AirbrakeSubscriber*",
                      "ErrorReporting::AirbrakeJobHook*"] do
  let(:sent) { [] }
  let(:worker) { Class.new { include SolidQueue::AppExecutor }.new }

  before do
    # The queue tables are built in the example's transaction (see spec/jobs/failed_job_cleanup_job_spec.rb).
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") }
    allow(Airbrake).to receive(:configured?).and_return(true)
    # The hook builds its notice first and sends that; the subscriber sends the error itself.
    allow(Airbrake).to receive(:notify) do |what, *|
      sent << (what.is_a?(Airbrake::Notice) ? :airbrake_hook : :subscriber)
    end
    stub_const("BrokenJob", Class.new(ApplicationJob) { def perform = raise(ArgumentError, "boom") })
    stub_const("GivingUpJob", Class.new(BrokenJob) { retry_on ArgumentError, attempts: 1 })
    stub_const("BrokenMailer", Class.new(ApplicationMailer) { def boom = raise(ArgumentError, "boom") })
  end

  def run_under_solid_queue(job)
    SolidQueue::Job.enqueue(job)
    process = SolidQueue::Process.register(kind: "Worker", name: "spec", pid: Process.pid)
    SolidQueue::ReadyExecution.claim("*", 1, process.id)
    claimed = SolidQueue::ClaimedExecution.last
    expect { worker.wrap_in_app_executor { claimed.perform } }.to raise_error(StandardError)
    expect(SolidQueue::FailedExecution.count).to eq(1)
  end

  def broken_mail = ApplicationMailDeliveryJob.new("BrokenMailer", "boom", "deliver_now", args: [])

  it "sends a job's error through Airbrake's hook alone" do
    run_under_solid_queue(BrokenJob.new)

    expect(sent).to eq([:airbrake_hook])
  end

  it "sends a mail job's error once, from the subscriber, as the hook does not see it" do
    run_under_solid_queue(broken_mail)

    expect(sent).to eq([:subscriber])
  end

  it "sends an error whose retries are used up once, from the subscriber" do
    run_under_solid_queue(GivingUpJob.new)

    expect(sent).to eq([:subscriber])
  end

  it "sends a mail job's error whose retries are used up once, from the subscriber" do
    stub_const("BrokenMailer", Class.new(ApplicationMailer) { def boom = raise(Timeout::Error, "slow") })
    job = broken_mail
    job.exception_executions = { ApplicationMailDeliveryJob::TRANSIENT_ERRORS.to_s => ApplicationMailDeliveryJob::RETRY_WAITS.size }

    run_under_solid_queue(job)

    expect(sent).to eq([:subscriber])
  end

  it "sends a failure from before the job ran once, from the subscriber" do
    SolidQueue::Job.enqueue(BrokenJob.new)
    hide_const("BrokenJob")
    process = SolidQueue::Process.register(kind: "Worker", name: "spec", pid: Process.pid)
    SolidQueue::ReadyExecution.claim("*", 1, process.id)

    expect { worker.wrap_in_app_executor { SolidQueue::ClaimedExecution.last.perform } }.to raise_error(StandardError)

    expect(sent).to eq([:subscriber])
  end
end
