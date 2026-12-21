# frozen_string_literal: true

require "rails_helper"

RSpec.describe RecordedErrorCleanupJob do
  include ActiveSupport::Testing::TimeHelpers

  def recorded(at:)
    RecordedError.create!(reference: "3f2a9c1e", request_id: "3f2a9c1e-7b64", error_class: "RuntimeError",
                          message: "boom", source: "static_pages#home", http_method: "GET", path: "/",
                          handled: false, occurred_at: at)
  end

  it "deletes only recorded errors older than 30 days, and is safe to run twice" do
    travel_to(Time.zone.local(2026, 11, 10, 3, 20)) do
      recorded(at: 30.days.ago - 1.minute)
      kept = [recorded(at: 30.days.ago + 1.minute), recorded(at: 1.hour.ago)]

      described_class.perform_now
      expect(RecordedError.pluck(:id)).to match_array(kept.map(&:id))

      expect { described_class.perform_now }.not_to change(RecordedError, :count)
    end
  end
end
