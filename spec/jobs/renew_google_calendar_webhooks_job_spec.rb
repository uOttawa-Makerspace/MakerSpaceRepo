# frozen_string_literal: true

require "rails_helper"

# Google is stubbed at the HTTP boundary (events.watch and channels.stop); the registrar's own behaviour is in
# spec/services/google_calendar/webhook_registrar_spec.rb.
RSpec.describe RenewGoogleCalendarWebhooksJob, type: :job do
  include ActiveSupport::Testing::TimeHelpers

  let(:watch_url) { "https://www.googleapis.com/calendar/v3/calendars/primary/events/watch" }
  let(:authorizer) { Class.new { def apply!(headers) = headers["Authorization"] = "Bearer test-token" }.new }

  around { |example| freeze_time { example.run } }

  before do
    allow(GoogleCalendar::ServiceAccount).to receive(:authorizer).and_return(authorizer)
    stub_request(:post, watch_url).to_return(
      status: 200, headers: { "Content-Type" => "application/json" },
      body: { kind: "api#channel", id: "google-chan", resourceId: "google-res",
              expiration: ((Time.current + 7.days).to_f * 1000).to_i.to_s }.to_json
    )
  end

  it "registers a channel when none stays live" do
    expect { described_class.perform_now }.to change(GoogleCalendarChannel, :count).from(0).to(1)
    expect(a_request(:post, watch_url)).to have_been_made.once
  end

  it_behaves_like "a job that is safe to run twice" do
    let(:run_job) { -> { described_class.perform_now } }
    let(:stored_state) { -> { SafeToRunTwice.table(GoogleCalendarChannel) } }
  end
end
