# frozen_string_literal: true

require "rails_helper"

# The push channels Google sends calendar changes to: which pushes are accepted.
RSpec.describe GoogleCalendarChannel, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  around { |example| travel_to(Time.utc(2027, 4, 1, 12)) { example.run } }

  def channel(id, expires_at: 1.day.from_now, resource_id: "resource-#{id}")
    described_class.create!(channel_id: id, resource_id: resource_id, expires_at: expires_at)
  end

  describe ".current" do
    it "is the live channel that expires last" do
      channel("expired", expires_at: 1.second.ago)
      channel("sooner", expires_at: 2.days.from_now)
      latest = channel("latest", expires_at: 5.days.from_now)
      channel("middle", expires_at: 3.days.from_now)

      expect(described_class.current).to eq(latest)
    end

    it "is nil when every channel has expired" do
      channel("expired", expires_at: Time.current)

      expect(described_class.current).to be_nil
    end
  end

  describe ".token_for" do
    # A channel keeps the token it was registered with, so the derivation must not change under it.
    it "is the channel id signed with a key from the app's secret" do
      key = Rails.application.key_generator.generate_key("google calendar channel token")

      expect(described_class.token_for("abc")).to eq(OpenSSL::HMAC.hexdigest("SHA256", key, "abc"))
      expect(described_class.token_for(12)).to eq(described_class.token_for("12"))
      expect(described_class.token_for("abd")).not_to eq(described_class.token_for("abc"))
    end
  end

  describe ".valid_channel?" do
    let!(:live) { channel("live") }
    let(:token) { described_class.token_for("live") }

    it "accepts a live channel with its resource id and token" do
      expect(described_class.valid_channel?("live", "resource-live", token)).to be(true)
    end

    it "refuses another resource id, another channel's token and an unknown channel" do
      channel("other")

      expect(described_class.valid_channel?("live", "resource-other", token)).to be(false)
      expect(described_class.valid_channel?("live", "resource-live", described_class.token_for("other"))).to be(false)
      unknown = described_class.token_for("unknown")
      expect(described_class.valid_channel?("unknown", "resource-live", unknown)).to be(false)
    end

    it "refuses a push that names another channel than the one its resource id and token belong to" do
      expect(described_class.valid_channel?("unknown", "resource-live", token)).to be(false)
    end

    it "refuses an expired channel" do
      channel("gone", expires_at: 1.second.ago)

      expect(described_class.valid_channel?("gone", "resource-gone", described_class.token_for("gone"))).to be(false)
    end

    it "refuses a push that lacks any of the three" do
      [[nil, "resource-live", token], ["", "resource-live", token], ["live", nil, token], ["live", "", token],
       ["live", "resource-live", nil], ["live", "resource-live", ""]].each do |push|
        expect(described_class.valid_channel?(*push)).to be(false), push.inspect
      end
    end
  end
end
