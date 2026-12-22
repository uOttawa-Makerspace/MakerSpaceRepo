# frozen_string_literal: true

# A job may run twice: a retry, a duplicate delivery, a worker that died after its work (AGENTS.md, "Work that can
# run twice"). SafeToRunTwice runs a job twice with the same arguments and reports what the second run did that
# the first run had already done.
#
# Only the state the caller lists is compared: a row written to a table (or a file) that `state` leaves out is not
# seen. List every table the job can write, not only the ones the setup happens to reach.
#
# The caller supplies the setup and what to compare:
#   run:            a callable that performs the job with fixed arguments;
#   state:          a callable returning the stored data to compare: SafeToRunTwice.table(Model, ...) for every
#                   column of every row, or the columns and files that matter;
#   outside_writes: a callable returning, so far, the calls that change something outside the app and do not go
#                   over HTTP (a stubbed client). Give each call its target and what it sends. The HTTP requests
#                   WebMock saw that are not GET or HEAD are always counted too. Reads change nothing and may repeat;
#   repeat_reason:  only for a job that sends the same write again on purpose because the other end answers a repeat
#                   with "already done" (a delete of a gone event, an event created under an id it already has).
#                   Give the reason as a sentence. The second run must then make exactly the writes the first made
#                   (same calls, targets and payloads), or none;
#   requeue_reason: only for a job that queues the same jobs again on purpose, each of them safe to run twice. Give
#                   the reason as a sentence. The second run must then queue exactly the jobs the first queued
#                   (same classes and arguments), or none. Mail jobs are never excused.
#
# Problems found:
#   - the first run did nothing at all (no stored change, no mail, no outside write, no job queued): a second run
#     after it proves nothing, so the setup must give the job work;
#   - the second run changed the stored data again;
#   - the second run sent or queued a mail;
#   - the second run made an outside write (unless a repeat_reason covers it);
#   - the second run queued a job (unless a requeue_reason covers it).
module SafeToRunTwice
  READS = %i[get head].freeze

  module_function

  def problems(run:, state:, outside_writes: -> { [] }, repeat_reason: nil, requeue_reason: nil)
    writes = -> { webmock_writes + outside_writes.call }
    before = state.call
    first = observe(run, state, writes)
    second = observe(run, state, writes)

    [first_run_problem(before, first), data_problem(first, second), mail_problem(second),
     write_problem(first, second, repeat_reason), job_problem(first, second, requeue_reason)].compact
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
    return if excused?(first[:writes], second[:writes], repeat_reason)

    "the second run made #{second[:writes].size} outside write(s): #{second[:writes].join(', ')}; " \
      "the first made #{first[:writes].size}: #{first[:writes].join(', ')}"
  end

  def job_problem(first, second, requeue_reason)
    return if excused?(first[:jobs], second[:jobs], requeue_reason)

    queued_first = first[:jobs].join(", ").presence || "nothing"
    "the second run queued #{second[:jobs].join(', ')}; the first queued #{queued_first}"
  end

  # A second run that did nothing is fine; one that did the same again needs a reason.
  def excused?(first, second, reason)
    second.empty? || (reason.present? && second.map(&:to_s).sort == first.map(&:to_s).sort)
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

      ["#{signature.method.to_s.upcase} #{signature.uri} #{signature.body}".strip] * times
    end
  end

  # Mail delivered now plus mail queued with deliver_later.
  def mail_count
    ActionMailer::Base.deliveries.size + enqueued.count { |job| mail_job?(job) }
  end

  def enqueued = ActiveJob::Base.queue_adapter.enqueued_jobs

  def mail_job?(job) = job[:job] <= ActionMailer::MailDeliveryJob

  # The other jobs queued so far, as "Class arguments", including those a perform_enqueued_jobs block already ran.
  def queued_jobs
    (enqueued + ActiveJob::Base.queue_adapter.performed_jobs)
      .reject { |job| mail_job?(job) }
      .map { |job| "#{job[:job].name}#{job[:args].inspect}" }
  end

  # The entries of +after+ that +before+ did not hold, counted per entry: a list may put a repeat anywhere.
  def added(before, after)
    left = before.tally
    after.reject do |entry|
      next false unless left[entry].to_i.positive?

      left[entry] -= 1
      true
    end
  end

  def observe(run, state, outside_writes)
    mails = mail_count
    jobs = queued_jobs
    writes = outside_writes.call.dup
    run.call
    made = added(writes, outside_writes.call)
    queued = added(jobs, queued_jobs)
    { state: state.call, mails: mail_count - mails, writes: made, jobs: queued,
      did_something: made.any? || mail_count > mails || queued.any? }
  end

  def state_diff(first, second)
    return "#{first.inspect} became #{second.inspect}" unless first.is_a?(Hash) && second.is_a?(Hash)

    (first.keys | second.keys).reject { |k| first[k] == second[k] }
                              .map { |k| "#{k}: #{first[k].inspect} became #{second[k].inspect}" }.join("; ")
  end
end

# it_behaves_like "a job that is safe to run twice" do
#   let(:run_job) { -> { described_class.perform_now(arg) } }
#   let(:stored_state) { -> { SafeToRunTwice.table(Thing, Other) } }   # every table the job can write
#   let(:outside_writes) { -> { fake.calls.select { ... } } }   # optional, added to the HTTP writes
#   let(:repeat_reason) { "Google answers a repeat delete with 404, which the job counts as done" }   # optional
#   let(:requeue_reason) { "the queued job is itself safe to run twice" }   # optional
# end
RSpec.shared_examples "a job that is safe to run twice" do
  let(:outside_writes) { -> { [] } }
  let(:repeat_reason) { nil }
  let(:requeue_reason) { nil }

  it "leaves the same stored data, sends no second mail and makes no second outside write when run again" do
    problems = SafeToRunTwice.problems(run: run_job, state: stored_state, outside_writes: outside_writes,
                                       repeat_reason: repeat_reason, requeue_reason: requeue_reason)

    expect(problems).to be_empty, problems.join("\n")
  end
end
