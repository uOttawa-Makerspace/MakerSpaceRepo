# frozen_string_literal: true

require "rails_helper"

# The guard behind the "a job that is safe to run twice" shared example: it has to pass a job that is safe and fail
# each way a job can be unsafe, or a green job spec means nothing.
RSpec.describe SafeToRunTwice do
  include ActiveJob::TestHelper

  def problems_of(**options, &job)
    SafeToRunTwice.problems(run: job, state: -> { Setting.order(:key).pluck(:key, :value) }, **options)
  end

  it "passes a job whose second run finds the work done" do
    expect(problems_of { Setting.swap("guard_probe", nil, "done") }).to be_empty
  end

  it "fails a job that stores something new on every run" do
    runs = 0
    problems = problems_of { Setting.set("guard_probe", (runs += 1).to_s) }

    expect(problems.join).to include("the second run changed the stored data")
  end

  it "fails a job whose first run does nothing, so a second run proves nothing" do
    expect(problems_of { nil }.join).to include("the first run changed nothing")
  end

  it "counts a mail delivered on the first run as work, and fails a mail on the second" do
    first = true
    problems = problems_of do
      Setting.swap("guard_probe", nil, "done")
      ActionMailer::Base.deliveries << Mail.new(to: "a@example.test") if first
      first = false
    end
    expect(problems).to be_empty

    second = problems_of { ActionMailer::Base.deliveries << Mail.new(to: "a@example.test") }
    expect(second.join).to include("sent or queued 1 mail")
  end

  it "fails a mail queued with deliver_later on the second run" do
    problems = problems_of do
      Setting.swap("guard_probe", nil, "done")
      ApplicationMailDeliveryJob.perform_later("LockerMailer", "rental_expired", "deliver_now", args: [])
    end

    expect(problems.join).to include("sent or queued 1 mail")
  end

  it "fails an outside write on the second run, and lets a read repeat" do
    stub_request(:any, "https://outside.example.test/thing").to_return(status: 200)
    read = problems_of do
      Setting.swap("guard_probe", nil, "done")
      Net::HTTP.get(URI("https://outside.example.test/thing"))
    end
    write = problems_of do
      Setting.swap("guard_probe", nil, "done")
      Net::HTTP.post(URI("https://outside.example.test/thing"), "x")
    end

    expect(read).to be_empty
    expect(write.join).to include("made 1 outside write").and include("POST https://outside.example.test:443/thing")
  end

  it "takes the outside writes from the caller when the job does not use HTTP" do
    calls = []
    problems = problems_of(outside_writes: -> { calls }) do
      Setting.swap("guard_probe", nil, "done") && calls << "delete draft 1"
    end
    second_run = problems_of(outside_writes: -> { calls }) { calls << "delete draft 2" }

    expect(problems).to be_empty
    expect(second_run.join).to include("made 1 outside write(s): delete draft 2")
  end

  it "lets a declared repeat make as many outside writes as the first run, and no more" do
    calls = []
    delete_once_per_run = lambda do
      Setting.swap("guard_probe", nil, "done")
      calls << "DELETE x"
    end

    same = problems_of(outside_writes: -> { calls }, repeat_reason: "a repeat is answered with 404",
                       &delete_once_per_run)
    undeclared = problems_of(outside_writes: -> { calls }, &delete_once_per_run)

    expect(same).to be_empty
    expect(undeclared.join).to include("made 1 outside write")
  end

  it "fails a declared repeat that makes more outside writes than the first run" do
    calls = []
    runs = 0
    problems = problems_of(outside_writes: -> { calls }, repeat_reason: "a repeat delete is answered with 404") do
      Setting.swap("guard_probe", nil, "done")
      (runs += 1).times { calls << "DELETE x" }
    end

    expect(problems.join).to include("made 2 outside write(s)")
  end

  it "fails a declared repeat that writes something else, with as many writes as the first run" do
    calls = []
    problems = problems_of(outside_writes: -> { calls }, repeat_reason: "a repeat is answered with 409") do
      Setting.swap("guard_probe", nil, "done")
      calls << "insert event #{SecureRandom.uuid}"
    end

    expect(problems.join).to include("made 1 outside write(s): insert event")
  end

  it "names the write the second run made, wherever WebMock keeps it" do
    stub_request(:post, /outside\.example\.test/).to_return(status: 200)
    post = ->(path) { Net::HTTP.post(URI("https://outside.example.test/#{path}"), "body of #{path}") }
    runs = 0
    problems = problems_of do
      Setting.swap("guard_probe", nil, "done")
      ((runs += 1) == 1 ? %w[first other] : %w[first]).each(&post)
    end

    named = "made 1 outside write(s): POST https://outside.example.test:443/first body of first;"
    expect(problems.join).to include(named)
  end

  it "counts HTTP writes also when the caller lists its own writes" do
    stub_request(:post, "https://outside.example.test/thing").to_return(status: 200)
    problems = problems_of(outside_writes: -> { [] }) do
      Setting.swap("guard_probe", nil, "done")
      Net::HTTP.post(URI("https://outside.example.test/thing"), "x")
    end

    expect(problems.join).to include("made 1 outside write(s): POST")
  end

  it "fails a job queued again on the second run" do
    problems = problems_of do
      Setting.swap("guard_probe", nil, "done")
      CardTapJob.perform_later("card", 1)
    end

    expect(problems.join).to include('the second run queued CardTapJob["card", 1]')
  end

  it "lets a declared requeue queue the same jobs, and no others" do
    runs = 0
    same = problems_of(requeue_reason: "safe to run twice") do
      Setting.swap("guard_probe", nil, "done")
      CardTapJob.perform_later("card", 1)
    end
    other = problems_of(requeue_reason: "safe to run twice") do
      CardTapJob.perform_later("card", runs += 1)
    end

    expect(same).to be_empty
    expect(other.join).to include('queued CardTapJob["card", 2]')
  end

  it "sees a job that a perform_enqueued_jobs block already ran" do
    problems = problems_of do
      Setting.swap("guard_probe", nil, "done")
      perform_enqueued_jobs { KioskSignEventCleanupJob.perform_later }
    end

    expect(problems.join).to include("queued KioskSignEventCleanupJob[]")
  end

  context "as a shared example" do
    it_behaves_like "a job that is safe to run twice" do
      let(:run_job) { -> { Setting.swap("guard_probe", nil, "done") } }
      let(:stored_state) { -> { Setting.get("guard_probe") } }
    end
  end
end
