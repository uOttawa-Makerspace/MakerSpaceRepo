# frozen_string_literal: true

require "rails_helper"

# Real second connections, deterministic interleaving (see training_session_certify_concurrency_spec).
RSpec.describe GoogleCalendar::WebhookRegistrar, "overlapping runs", type: :service do
  self.use_transactional_tests = false

  let(:watch_url) { "https://www.googleapis.com/calendar/v3/calendars/primary/events/watch" }
  let(:stop_url) { "https://www.googleapis.com/calendar/v3/channels/stop" }

  let(:authorizer) { Class.new { def apply!(headers) = headers["Authorization"] = "Bearer test-token" }.new }

  before do
    GoogleCalendarChannel.delete_all
    allow(GoogleCalendar::ServiceAccount).to receive(:authorizer).and_return(authorizer)
  end

  after { GoogleCalendarChannel.delete_all }

  def blocked_backends
    ActiveRecord::Base.connection.select_value(
      "SELECT count(*) FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND datname = current_database()"
    ).to_i
  end

  # Google answers each watch with a new channel (chan-1, chan-2, ...); the call made from the thread in @first
  # waits inside Google until @resume is signalled.
  def stub_google
    @paused = Queue.new
    @resume = Queue.new
    @calls = 0
    @mutex = Mutex.new
    stub_request(:post, watch_url).to_return { watch_response }
    stub_request(:post, stop_url).to_return(status: 204, body: "")
  end

  def watch_response
    n = @mutex.synchronize { @calls += 1 }
    pause_first_caller
    expiration = ((Time.current + 7.days).to_f * 1000).to_i.to_s
    { status: 200, headers: { "Content-Type" => "application/json" },
      body: { id: "chan-#{n}", resourceId: "res-#{n}", expiration: expiration }.to_json }
  end

  def pause_first_caller
    return unless Thread.current == @first

    @first = nil
    @paused << true
    ThreadPause.park(@resume)
  end

  # Runs the method twice: the first run pauses inside Google, the second must wait on the advisory lock.
  # Returns both threads' values.
  def run_overlapping(method)
    stub_google
    threads = []
    begin
      threads << start_paused_run(method)
      threads << in_thread { described_class.public_send(method) }
      expect(waits_on_lock?(threads.last)).to be(true) # not running alongside the first
    ensure
      @resume << true
      threads.each { |t| t.join(ThreadPause::AWAIT_TIMEOUT) }
    end
    threads.map(&:value)
  end

  def start_paused_run(method)
    thread = in_thread do
      @first = Thread.current
      described_class.public_send(method)
    end
    ThreadPause.await(@paused, "the first registration")
    thread
  end

  def waits_on_lock?(thread)
    deadline = Time.current + 5
    Thread.pass until blocked_backends.positive? || !thread.alive? || Time.current > deadline
    thread.alive?
  end

  it "serialises two registrations and leaves exactly one live channel: the newest" do
    values = run_overlapping(:register!)

    expect(values.grep(StandardError)).to be_empty
    expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["chan-2"])
    expect(a_request(:post, stop_url).with { |r| JSON.parse(r.body)["id"] == "chan-1" }).to have_been_made.once
    expect(a_request(:post, stop_url)).to have_been_made.once
  end

  it "registers once when two renewals overlap: the second sees the first's channel and does nothing" do
    GoogleCalendarChannel.create!(channel_id: "ending", resource_id: "res-ending", expires_at: 1.day.from_now)
    values = run_overlapping(:renew!)

    expect(values.grep(StandardError)).to be_empty
    expect(values.last).to be_nil
    expect(a_request(:post, watch_url)).to have_been_made.once
    expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["chan-1"])
    expect(a_request(:post, stop_url).with { |r| JSON.parse(r.body)["id"] == "ending" }).to have_been_made.once
  end
end
