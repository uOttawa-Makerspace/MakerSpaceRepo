# frozen_string_literal: true

require "rails_helper"

RSpec.describe LockerExpiryNoticeJob, type: :job,
  mutant_expression: ["LockerExpiryNoticeJob*", "LockerRental#send_expiry_notice!"] do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let!(:rental) { create(:locker_rental, :active, owned_until: 2.days.ago) }

  before { ActionMailer::Base.deliveries.clear }

  it "sends the notice and records it" do
    perform_enqueued_jobs { described_class.perform_later(rental) }

    expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[rental.rented_by.email]])
    expect(rental.reload.notified_of_cancellation_at).to be_present
  end

  ApplicationMailDeliveryJob::TRANSIENT_ERRORS.each do |error_class|
    it "tries again after the first wait when the mail fails with #{error_class}, leaving the rental unclaimed" do
      mail = instance_double(ActionMailer::MessageDelivery)
      allow(mail).to receive(:deliver_now).and_raise(error_class, "refused")
      allow(LockerMailer).to receive(:with).and_return(double("parameterized mailer", rental_expired: mail))
      now = whole_second_now

      travel_to(now) do
        described_class.perform_later(rental)
        perform_enqueued_jobs(only: described_class)

        retry_job = enqueued_jobs.last
        expect(retry_job[:job]).to eq(described_class)
        expect(retry_job[:at] - now.to_f).to eq(ApplicationMailDeliveryJob::RETRY_WAITS.first.to_i)
      end
      expect(rental.reload).to have_attributes(notified_of_cancellation_at: nil, contacted_for_clearance: false)
      expect(ActionMailer::Base.deliveries).to be_empty
    end
  end

  it "discards the job, sends nothing and logs a warning when the rental was deleted before it ran" do
    described_class.perform_later(rental)
    rental.destroy!
    allow(Rails.logger).to receive(:warn)

    expect { perform_enqueued_jobs }.not_to raise_error

    expect(ActionMailer::Base.deliveries).to be_empty
    expect(Rails.logger).to have_received(:warn).with(/Discarded LockerExpiryNoticeJob .+/)
  end

  describe "run twice" do
    around { |example| freeze_time { example.run } }

    it_behaves_like "a job that is safe to run twice" do
      let(:run_job) { -> { described_class.perform_now(rental) } }
      let(:stored_state) { -> { SafeToRunTwice.table(LockerRental) } }
    end
  end
end
