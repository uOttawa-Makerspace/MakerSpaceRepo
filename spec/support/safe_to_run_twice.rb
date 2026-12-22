# frozen_string_literal: true

# A job may run twice: a retry, a duplicate delivery, a worker that died after its work (AGENTS.md, "Work that can
# run twice"). SafeToRunTwice runs a job twice with the same arguments and reports what the second run did that
# the first run had already done.
#
# The caller supplies the setup and what to compare:
#   run:            a callable that performs the job with fixed arguments;
#   state:          a callable returning the stored data to compare: SafeToRunTwice.table(Model, ...) for every
#                   column of every row, or the columns and files that matter;
#   outside_writes: a callable returning, so far, every call that changes something outside the app (default:
#                   the HTTP requests WebMock saw that are not GET or HEAD). Reads change nothing and may repeat;
#   repeat_reason:  only for a job that sends the same write again on purpose because the other end answers a repeat
#                   with "already done" (a delete of a gone event, an event created under an id it already has).
#                   Give the reason as a sentence. The second run may then make as many outside writes as the first,
#                   and no more.
#
# Problems found:
#   - the first run did nothing at all (no stored change, no mail, no outside write, no job queued): a second run
#     after it proves nothing, so the setup must give the job work;
#   - the second run changed the stored data again;
#   - the second run sent or queued a mail;
#   - the second run made an outside write (or more of them than the first run, when it declared a repeat_reason).
module SafeToRunTwice
  READS = %i[get head].freeze

  module_function

  def problems(run:, state:, outside_writes: method(:webmock_writes), repeat_reason: nil)
    before = state.call
    first = observe(run, state, outside_writes)
    second = observe(run, state, outside_writes)

    [first_run_problem(before, first), data_problem(first, second), mail_problem(second),
     write_problem(first, second, repeat_reason)].compact
  end

  def first_run_problem(before, first)
    return if first[:did_something] || first[:state] != before

    "the first run changed nothing (no stored data, no mail, no outside write, no job queued): give it work in " \
      "the setup, or a second run proves nothing"
  end

  def data_problem(first, second)
    return if second[:state] == first[:state]

    "the second run changed the stored data: #{state_diff(first[:state], second[:state])}"
  end

  def mail_problem(second)
    "the second run sent or queued #{second[:mails]} mail(s)" if second[:mails].positive?
  end

  def write_problem(first, second, repeat_reason)
    return if second[:writes].size <= (repeat_reason ? first[:writes].size : 0)

    "the second run made #{second[:writes].size} outside write(s), the first #{first[:writes].size}: " \
      "#{second[:writes].join(', ')}"
  end

  # Every column of every row of the models, in primary key order: a state that sees any rewrite, including a
  # timestamp moved by a run that had nothing to do.
  def table(*models)
    models.map { |model| model.order(model.primary_key).map(&:attributes) }
  end

  # The requests WebMock saw that change something at the other end.
  def webmock_writes
    WebMock::RequestRegistry.instance.requested_signatures.hash.flat_map do |signature, times|
      next [] if READS.include?(signature.method)

      ["#{signature.method.to_s.upcase} #{signature.uri}"] * times
    end
  end

  # Mail delivered now plus mail queued with deliver_later.
  def mail_count
    ActionMailer::Base.deliveries.size + enqueued.count { |job| job[:job] <= ActionMailer::MailDeliveryJob }
  end

  def enqueued = ActiveJob::Base.queue_adapter.enqueued_jobs

  def observe(run, state, outside_writes)
    mails = mail_count
    jobs = enqueued.size
    writes = outside_writes.call.size
    run.call
    made = outside_writes.call.drop(writes)
    { state: state.call, mails: mail_count - mails, writes: made,
      did_something: made.any? || mail_count > mails || enqueued.size > jobs }
  end

  def state_diff(first, second)
    return "#{first.inspect} became #{second.inspect}" unless first.is_a?(Hash) && second.is_a?(Hash)

    (first.keys | second.keys).reject { |k| first[k] == second[k] }
                              .map { |k| "#{k}: #{first[k].inspect} became #{second[k].inspect}" }.join("; ")
  end
end

# it_behaves_like "a job that is safe to run twice" do
#   let(:run_job) { -> { described_class.perform_now(arg) } }
#   let(:stored_state) { -> { SafeToRunTwice.table(Thing, Other) } }   # every column of every row
#   let(:outside_writes) { -> { fake.calls.select { ... } } }   # optional
#   let(:repeat_reason) { "Google answers a repeat delete with 404, which the job counts as done" }   # optional
# end
RSpec.shared_examples "a job that is safe to run twice" do
  let(:outside_writes) { SafeToRunTwice.method(:webmock_writes) }
  let(:repeat_reason) { nil }

  it "leaves the same stored data, sends no second mail and makes no second outside write when run again" do
    problems = SafeToRunTwice.problems(run: run_job, state: stored_state, outside_writes: outside_writes,
                                       repeat_reason: repeat_reason)

    expect(problems).to be_empty, problems.join("\n")
  end
end
