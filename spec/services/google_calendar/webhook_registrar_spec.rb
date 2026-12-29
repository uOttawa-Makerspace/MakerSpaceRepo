# frozen_string_literal: true

require "rails_helper"

# Chunk 18 (carried over from chunk 11): GoogleCalendar::WebhookRegistrar and
# RenewGoogleCalendarWebhooksJob. Google is stubbed at the HTTP boundary
# (events.watch); the service-account authorizer is replaced by a request signer.
RSpec.describe GoogleCalendar::WebhookRegistrar do
  include Chunk18GoogleHelpers
  include ActiveSupport::Testing::TimeHelpers

  WATCH_URL = "https://www.googleapis.com/calendar/v3/calendars/primary/events/watch"

  let(:authorizer) do
    Class.new { def apply!(headers) = headers["Authorization"] = "Bearer test-token" }.new
  end
  let(:expiration_ms) { ((Time.current + 7.days).to_f * 1000).to_i }

  before { allow(GoogleCalendar::ServiceAccount).to receive(:authorizer).and_return(authorizer) }

  def stub_watch(id: "google-chan", resource_id: "google-res", expiration: expiration_ms)
    stub_request(:post, WATCH_URL).to_return(
      status: 200, headers: { "Content-Type" => "application/json" },
      body: { kind: "api#channel", id: id, resourceId: resource_id, expiration: expiration.to_s }.to_json
    )
  end

  describe ".register!" do
    it "POSTs a web_hook channel (random uuid id, staging address outside production) and stores the returned channel" do
      stub_watch
      expect { described_class.register! }.to change(GoogleCalendarChannel, :count).by(1)

      expect(a_request(:post, WATCH_URL).with { |req|
        body = JSON.parse(req.body)
        req.headers["Authorization"] == "Bearer test-token" &&
          body["type"] == "web_hook" && body["address"] == "https://staging.makerepo.com/google/calendar/webhook" &&
          body["id"].match?(/\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/) && body["token"] == GoogleCalendarChannel.token_for(body["id"])
      }).to have_been_made.once

      channel = GoogleCalendarChannel.last
      expect(channel).to have_attributes(channel_id: "google-chan", resource_id: "google-res", sync_token: nil)
      expect(channel.expires_at).to be_within(1.second).of(Time.at(expiration_ms / 1000))
    end

    it "registers the production URL only when Rails.env is production, staging for every other env" do
      # the webhook address depends on Rails.env (makerepo.com in production, staging.makerepo.com otherwise); there is no configurable base URL
      expect(described_class.webhook_url).to eq("https://staging.makerepo.com/google/calendar/webhook")
      allow(Rails.env).to receive(:production?).and_return(true)
      expect(described_class.webhook_url).to eq("https://makerepo.com/google/calendar/webhook")
    end

    it "sends a token that is the channel's own, not another channel's" do
      stub_watch
      described_class.register!
      sent = nil
      expect(a_request(:post, WATCH_URL).with { |req| sent = JSON.parse(req.body) }).to have_been_made.once
      expect(sent["token"]).to eq(GoogleCalendarChannel.token_for(sent["id"]))
      expect(sent["token"]).not_to eq(GoogleCalendarChannel.token_for("another-channel"))
    end

    describe "the channel it replaces" do
      STOP_URL = "https://www.googleapis.com/calendar/v3/channels/stop"

      def old_channel(id, expires_at: 3.days.from_now, sync_token: nil)
        GoogleCalendarChannel.create!(channel_id: id, resource_id: "res-#{id}", expires_at: expires_at, sync_token: sync_token)
      end

      def stub_stop(status: 204)
        stub_request(:post, STOP_URL).to_return(status: status, body: status == 204 ? "" : { error: { code: status } }.to_json,
                                                headers: { "Content-Type" => "application/json" })
      end

      it "stops a live older channel at Google and removes its row, leaving only the new one" do
        old_channel("week-1")
        stub_watch(id: "week-2")
        stub_stop
        described_class.register!
        expect(a_request(:post, STOP_URL).with { |r| JSON.parse(r.body).values_at("id", "resourceId") == %w[week-1 res-week-1] })
          .to have_been_made.once
        expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["week-2"])
      end

      it "replaces a live channel even when it has most of its week left (the manual re-registration)" do
        old_channel("fresh-yesterday", expires_at: 6.days.from_now, sync_token: "KEEP")
        stub_watch(id: "forced")
        stub_stop
        described_class.register!
        expect(a_request(:post, WATCH_URL)).to have_been_made.once
        expect(a_request(:post, STOP_URL).with { |r| JSON.parse(r.body)["id"] == "fresh-yesterday" })
          .to have_been_made.once
        expect(GoogleCalendarChannel.pluck(:channel_id, :sync_token)).to eq([%w[forced KEEP]])
      end

      it "drops an expired channel without calling Google" do
        old_channel("gone", expires_at: 1.day.ago)
        stub_watch(id: "fresh")
        described_class.register!
        expect(a_request(:post, STOP_URL)).not_to have_been_made
        expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["fresh"])
      end

      it "forgets a channel Google no longer knows (404 on stop)" do
        old_channel("unknown")
        stub_watch(id: "fresh")
        stub_stop(status: 404)
        described_class.register!
        expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["fresh"])
      end

      it "keeps the old row, reports, and still registers the new channel when Google's stop call fails with a server error" do
        old_channel("stuck")
        stub_watch(id: "fresh")
        stub_stop(status: 503)
        expect(Rails.error).to receive(:report).once
        expect { described_class.register! }.not_to raise_error
        expect(GoogleCalendarChannel.pluck(:channel_id)).to match_array(%w[stuck fresh])
      end

      it "stops the channel it just created and leaves the old ones intact when its row cannot be saved" do
        old_channel("week-1")
        stub_watch(id: "week-2", resource_id: "res-week-2")
        stub_stop
        allow(GoogleCalendarChannel).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, "db down")
        expect { described_class.register! }.to raise_error(ActiveRecord::StatementInvalid)
        expect(a_request(:post, STOP_URL).with { |r| JSON.parse(r.body).values_at("id", "resourceId") == %w[week-2 res-week-2] })
          .to have_been_made.once
        expect(a_request(:post, STOP_URL)).to have_been_made.once
        expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["week-1"])
      end

      it "reports a failing compensating stop and still raises the original error" do
        old_channel("week-1")
        stub_watch(id: "week-2")
        stub_stop(status: 503)
        allow(GoogleCalendarChannel).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, "db down")
        expect(Rails.error).to receive(:report).once
        expect { described_class.register! }.to raise_error(ActiveRecord::StatementInvalid, /db down/)
      end

      it "keeps the new channel and reports when a database error hits while an old channel is removed" do
        old_channel("week-1")
        stub_watch(id: "week-2")
        stub_stop
        allow_any_instance_of(GoogleCalendarChannel).to receive(:destroy!).and_raise(ActiveRecord::StatementInvalid, "db down")
        expect(Rails.error).to receive(:report).with(instance_of(ActiveRecord::StatementInvalid), hash_including(handled: true)).once
        expect { described_class.register! }.not_to raise_error
        expect(GoogleCalendarChannel.pluck(:channel_id)).to match_array(%w[week-1 week-2])
      end

      it "hands the calendar's newest sync token to the new channel" do
        old_channel("older", expires_at: 2.days.from_now, sync_token: "OLDER")
        old_channel("newer", expires_at: 4.days.from_now, sync_token: "NEWER")
        stub_watch(id: "fresh")
        stub_stop
        described_class.register!
        expect(GoogleCalendarChannel.find_by(channel_id: "fresh").sync_token).to eq("NEWER")
      end
    end

    it "raises (and stores nothing) when Google rejects the watch request" do
      stub_request(:post, WATCH_URL).to_return(status: 403, body: { error: { code: 403, message: "no" } }.to_json,
                                                headers: { "Content-Type" => "application/json" })
      expect { described_class.register! }.to raise_error(Google::Apis::ClientError)
      expect(GoogleCalendarChannel.count).to eq(0)
    end

    it "raises RecordInvalid when Google returns a channel id we already store" do
      GoogleCalendarChannel.create!(channel_id: "dup", resource_id: "r", expires_at: 1.week.from_now)
      stub_watch(id: "dup")
      stub_request(:post, "https://www.googleapis.com/calendar/v3/channels/stop").to_return(status: 204, body: "")
      expect { described_class.register! }.to raise_error(ActiveRecord::RecordInvalid)
    end
  end

  describe ".renew!" do
    let(:stop_url) { "https://www.googleapis.com/calendar/v3/channels/stop" }

    around { |example| travel_to(Time.zone.local(2026, 12, 9, 3, 0, 5)) { example.run } }

    def channel(id, expires_at, sync_token: nil)
      GoogleCalendarChannel.create!(channel_id: id, resource_id: "res-#{id}", expires_at:, sync_token:)
    end

    it "registers a channel when there is none" do
      stub_watch(id: "first")
      expect(described_class.renew!).to have_attributes(channel_id: "first")
      expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["first"])
    end

    it "replaces an expired channel (a missed week)" do
      channel("lapsed", 1.day.ago, sync_token: "LAPSED")
      stub_watch(id: "back")
      described_class.renew!
      expect(a_request(:post, stop_url)).not_to have_been_made
      expect(GoogleCalendarChannel.pluck(:channel_id, :sync_token)).to eq([%w[back LAPSED]])
    end

    it "replaces a live channel with 3.5 days or less left, stopping it and keeping its sync token" do
      channel("ending", 3.days.from_now + 12.hours, sync_token: "TOKEN")
      stub_watch(id: "next")
      stub_request(:post, stop_url).to_return(status: 204, body: "")
      described_class.renew!
      expect(a_request(:post, stop_url).with { |r| JSON.parse(r.body)["id"] == "ending" }).to have_been_made.once
      expect(GoogleCalendarChannel.pluck(:channel_id, :sync_token)).to eq([%w[next TOKEN]])
    end

    it "does nothing, and does not call Google, while a channel has more than 3.5 days left" do
      keep = channel("live", 3.days.from_now + 12.hours + 1.minute, sync_token: "TOKEN")
      expect(described_class.renew!).to be_nil
      expect(a_request(:any, /googleapis/)).not_to have_been_made
      expect(GoogleCalendarChannel.all).to contain_exactly(keep)
      expect(keep.reload).to have_attributes(sync_token: "TOKEN", expires_at: 3.days.from_now + 12.hours + 1.minute)
    end

    it "counts the channel with the most time left, ignoring an older one about to expire" do
      channel("leftover", 1.hour.from_now)
      fresh = channel("fresh", 6.days.from_now)
      described_class.renew!
      expect(a_request(:any, /googleapis/)).not_to have_been_made
      expect(GoogleCalendarChannel.where(channel_id: "fresh")).to contain_exactly(fresh)
    end

    it "registers once when run twice in a row" do
      channel("ending", 1.day.from_now)
      stub_watch(id: "next")
      stub_request(:post, stop_url).to_return(status: 204, body: "")
      described_class.renew!
      expect(described_class.renew!).to be_nil
      expect(a_request(:post, WATCH_URL)).to have_been_made.once
      expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["next"])
    end
  end

  describe ".renew! over a channel's week of daily 3am runs" do
    let(:stop_url) { "https://www.googleapis.com/calendar/v3/channels/stop" }
    let(:created_at) { Time.zone.local(2026, 12, 6, 3, 0, 9) } # day 0's run, a few seconds after 3am

    # A run at 3am (a few seconds after, but earlier in the minute than day 0's run, the unlucky side).
    def renew_on(day)
      travel_to(created_at.beginning_of_minute + day.days + 2.seconds) { described_class.renew! }
    end

    before do
      stub_request(:post, stop_url).to_return(status: 204, body: "")
      travel_to(created_at) do
        stub_watch(id: "day-0", expiration: ((created_at + 7.days).to_f * 1000).to_i)
        described_class.renew!
      end
      stub_watch(id: "renewed", expiration: ((created_at + 11.days).to_f * 1000).to_i)
    end

    it "leaves the channel alone on days 1 to 3 and replaces it on day 4, when it has 3 days left" do
      (1..3).each { |day| expect(renew_on(day)).to be_nil }
      expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["day-0"])
      expect(renew_on(4)).to have_attributes(channel_id: "renewed")
      expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["renewed"])
    end

    it "still replaces it before it expires when the runs of days 4 and 5 are both missed" do
      expect(renew_on(6)).to have_attributes(channel_id: "renewed")
      expect(a_request(:post, stop_url).with { |r| JSON.parse(r.body)["id"] == "day-0" }).to have_been_made.once
    end
  end

  describe RenewGoogleCalendarWebhooksJob do
    def channel(id, expires_at, sync_token: nil)
      GoogleCalendarChannel.create!(channel_id: id, resource_id: "res-#{id}", expires_at: expires_at, sync_token: sync_token)
    end

    it "leaves channels that expire in more than 3.5 days alone" do
      keep = channel("keep", 4.days.from_now)
      described_class.perform_now
      expect(a_request(:post, WATCH_URL)).not_to have_been_made
      expect(GoogleCalendarChannel.all).to contain_exactly(keep)
    end

    it "replaces channels expiring within 3.5 days (or already expired) by one fresh channel" do
      channel("soon", 1.day.from_now, sync_token: "TOKEN")
      channel("late", 1.hour.ago)
      stub_watch(id: "renewed")
      stub_request(:post, "https://www.googleapis.com/calendar/v3/channels/stop").to_return(status: 204, body: "")
      described_class.perform_now
      expect(WebMock).to have_requested(:post, WATCH_URL).once
      expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["renewed"])
      expect(GoogleCalendarChannel.find_by(channel_id: "renewed").sync_token).to eq("TOKEN")
    end

    it "registers a channel when there is none" do
      stub_watch(id: "first")
      described_class.perform_now
      expect(GoogleCalendarChannel.pluck(:channel_id)).to eq(["first"])
    end

    it "a failure while registering keeps the old row" do
      keep = channel("soon", 1.day.from_now)
      stub_request(:post, WATCH_URL).to_return(status: 500, body: "")
      expect { described_class.perform_now }.to raise_error(Google::Apis::ServerError)
      expect(GoogleCalendarChannel.all).to contain_exactly(keep)
    end
  end
end
