# frozen_string_literal: true

require "rails_helper"

# Edge rules of LockerRental pinned as they are: a missing renter, a missing decider, the draft sweep's delete cap, and
# an expiry notice for a renter with no email.
RSpec.describe LockerRental, type: :model do
  include ActiveJob::TestHelper

  it "treats a rental with no renter at all as not eligible",
    mutant_expression: ["LockerRental#renter_eligible?", "LockerRental"] do
    rental = build(:locker_rental, rented_by: nil)
    expect(rental.renter_eligible?(lock: false)).to be(false)
    expect(rental.renter_eligible?).to be(false)
  end

  it "refuses to take a cancelled rental to active when nobody is recorded as deciding it" do
    rental = create(:locker_rental, :active).tap { |r| r.update!(state: :cancelled) }
    rental.assign_attributes(state: :active, decided_by: nil)

    expect(rental).not_to be_valid
    expect(rental.errors.details[:state]).to include(error: :cancelled_cannot_change)
  end

  it "the draft sweep refuses, deleting nothing, a draft the rental does not back while deletes are capped" do
    fake = stub_shopify_admin!
    rental = create(:locker_rental, :active).tap { |r| r.update_column(:shopify_draft_order_id, "gid://shopify/DraftOrder/41") }

    outcome = described_class.reconcile_orphan_draft!(rental.id, "gid://shopify/DraftOrder/41", may_delete: false)
    expect(outcome).to have_attributes(reason: :delete_cap, value: nil)
    expect(fake.calls).to be_empty
    expect(rental.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/41")
  end

  it "sends no expiry notice to a renter with no email, logs the skip and leaves the rental unrecorded" do
    rental = create(:locker_rental, :active, owned_until: 2.days.ago)
    rental.rented_by.update_column(:email, "")
    lines = []

    expect(perform_enqueued_jobs { described_class.notify_expired_rentals!(log: ->(line) { lines << line }) }).to eq(0)
    expect(ActionMailer::Base.deliveries).to be_empty
    expect(rental.reload.notified_of_cancellation_at).to be_nil
    expect(lines).to eq(["Skipped Locker Rental ##{rental.id}: renter has no email address, not notified"])
  end
end
