# frozen_string_literal: true

require "rails_helper"

RSpec.describe GoogleCalendar::EventDeleteJob, type: :job do
  let(:service) { instance_double(Google::Apis::CalendarV3::CalendarService, "authorization=": nil) }
  let(:calendar_id) { "c_cal@group.calendar.google.com" }

  before { allow(Google::Apis::CalendarV3::CalendarService).to receive(:new).and_return(service) }

  def client_error(status) = Google::Apis::ClientError.new("failed", status_code: status)

  it "deletes the Google event" do
    expect(service).to receive(:delete_event).with(calendar_id, "abc123")
    described_class.perform_now("abc123", calendar_id, 7)
  end

  it "settles the pending removal once the copy is gone, and keeps it when Google fails" do
    GoogleCalendar::PendingChange.ask_removal(7, "abc123", calendar_id)
    allow(service).to receive(:delete_event).and_raise(Google::Apis::ServerError.new("down", status_code: 500))
    described_class.perform_now("abc123", calendar_id, 7)
    expect(GoogleCalendar::PendingChange.count).to eq(1)

    allow(service).to receive(:delete_event)
    described_class.perform_now("abc123", calendar_id, 7)
    expect(GoogleCalendar::PendingChange.count).to eq(0)
  end

  [404, 410].each do |status|
    it "counts a #{status} answer as done" do
      allow(service).to receive(:delete_event).and_raise(client_error(status))
      expect(Rails.error).not_to receive(:report)
      expect { described_class.perform_now("abc123", calendar_id, 7) }.not_to have_enqueued_job(described_class)
    end
  end

  it "settles the pending removal when Google answers 404 because the copy is already gone" do
    GoogleCalendar::PendingChange.ask_removal(7, "abc123", calendar_id)
    allow(service).to receive(:delete_event).and_raise(client_error(404))
    described_class.perform_now("abc123", calendar_id, 7)
    expect(GoogleCalendar::PendingChange.count).to eq(0)
  end

  it "reports any other client error and does not retry it" do
    allow(service).to receive(:delete_event).and_raise(client_error(403))
    expect(Rails.error).to receive(:report)
      .with(instance_of(Google::Apis::ClientError), hash_including(context: hash_including(google_event_id: "abc123")))
    expect { described_class.perform_now("abc123", calendar_id, 7) }.not_to have_enqueued_job(described_class)
  end

  it "retries a server error" do
    allow(service).to receive(:delete_event).and_raise(Google::Apis::ServerError.new("down", status_code: 500))
    expect { described_class.perform_now("abc123", calendar_id, 7) }.to have_enqueued_job(described_class).with("abc123", calendar_id, 7)
  end

  it "retries a failure to fetch the access token" do
    allow(GoogleCalendar::EventPublisher).to receive(:authorizer).and_raise(Signet::RemoteServerError, "down")
    expect { described_class.perform_now("abc123", calendar_id, 7) }.to have_enqueued_job(described_class).with("abc123", calendar_id, 7)
  end

  describe "run twice" do
    let!(:google_calls) { [] }

    before do
      GoogleCalendar::PendingChange.ask_removal(7, "abc123", calendar_id)
      deleted = []
      allow(service).to receive(:delete_event) do |calendar, google_event_id|
        google_calls << ["delete_event", calendar, google_event_id]
        raise client_error(404) if deleted.include?(google_event_id) # Google no longer has it

        deleted << google_event_id
      end
    end

    it_behaves_like "a job that is safe to run twice" do
      let(:run_job) { -> { described_class.perform_now("abc123", calendar_id, 7) } }
      let(:stored_state) { -> { SafeToRunTwice.table(GoogleCalendar::PendingChange) } }
      let(:outside_writes) { -> { google_calls } }
      let(:repeat_reason) { "a repeat removal is answered with 404 for a copy that is gone, which counts as done" }
    end
  end
end
