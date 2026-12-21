# frozen_string_literal: true

require "rails_helper"

# LockerRental::VoidedDraftCleanup: the drafts of voided locker checkouts queued for removal are removed at Shopify,
# each claimed first, and the outcome is recorded on the checkout. Shopify is stubbed (FakeShopifyAdmin).
RSpec.describe LockerRental::VoidedDraftCleanup, type: :model,
                                                  mutant_expression: ["LockerRental::VoidedDraftCleanup*",
                                                                      "LockerRental.settle_orphan_draft"] do
  include ActiveSupport::Testing::TimeHelpers

  let!(:fake) { stub_shopify_admin! }
  let(:reports) { [] }

  around { |example| travel_to(Time.zone.local(2026, 6, 1, 12)) { example.run } }

  before { allow(Rails.error).to receive(:report) { |error, **opts| reports << [error, opts] } }

  # A voided checkout of draft `gid`, queued for removal; the rental stores the draft unless `stored` says otherwise,
  # and Shopify lists the draft with `tags` (this environment's locker tags by default).
  def queued(gid, stored: gid, status: "OPEN", tags: nil, cleanup: "pending", id: nil)
    rental = create(:locker_rental, :await_payment).tap { |r| r.update_column(:shopify_draft_order_id, stored) }
    tags ||= [LockerRental.draft_order_operating_tag, "locker_rental:#{rental.id}"]
    fake.draft_pages = fake.draft_pages.presence || [[]]
    fake.draft_pages.first << { "id" => gid, "status" => status, "tags" => tags }
    fake.draft_statuses[gid] = status
    PaymentCheckout.create!(id: id, reference: rental, provider: "shopify", provider_id: gid, status: :void,
                            cleanup_status: cleanup, cleanup_queued_at: cleanup && 3.hours.ago)
  end

  def gid(number) = "gid://shopify/DraftOrder/#{number}"

  def told(message) = reports.select { |error, _| error.message == message }.map { |_, opts| opts[:context] }

  def deletes = fake.calls.count { |c| c[:query].include?("draftOrderDelete") }

  it "deletes a payable draft, records it, and forgets the rental's stored id" do
    checkout = queued(gid(1))
    fake.draft_id = gid(1)

    report = described_class.run
    expect(report.counts).to eq("deleted" => 1)
    expect(report.unresolved).to be_empty
    expect(fake.deleted_ids).to eq([gid(1)])
    expect(checkout.reload).to have_attributes(status: "void", cleanup_status: "deleted", cleanup_attempted_at: Time.current)
    expect(checkout.reference.reload.shopify_draft_order_id).to be_nil
    expect(reports).to be_empty
  end

  it "keeps a newer stored draft id: only the removed draft's id is forgotten" do
    checkout = queued(gid(2), stored: gid(3))
    fake.draft_id = gid(2)

    described_class.run
    expect(checkout.reload.cleanup_status).to eq("deleted")
    expect(checkout.reference.reload.shopify_draft_order_id).to eq(gid(3))
  end

  it "removes the draft of a checkout whose rental row is gone, and records it" do
    checkout = queued(gid(20))
    fake.draft_id = gid(20)
    LockerRental.where(id: checkout.reference_id).delete_all

    expect(described_class.run.counts).to eq("deleted" => 1)
    expect(checkout.reload.cleanup_status).to eq("deleted")
  end

  it "records a draft Shopify no longer has as gone, with no delete" do
    checkout = queued(gid(4))
    fake.missing_ids << gid(4)

    expect(described_class.run.counts).to eq("gone" => 1)
    expect(deletes).to eq(0)
    expect(checkout.reload.cleanup_status).to eq("gone")
    expect(checkout.reference.reload.shopify_draft_order_id).to be_nil
  end

  it "never deletes a paid draft: records it, marks its checkout paid and reports the checkout once" do
    checkout = queued(gid(5), status: "COMPLETED")

    expect(described_class.run.counts).to eq("paid" => 1)
    expect(deletes).to eq(0)
    expect(checkout.reload).to have_attributes(status: "paid", cleanup_status: "paid")
    expect(told(described_class::PAID_MESSAGE)).to eq([{ count: 1, payment_checkout_ids: [checkout.id] }])

    reports.clear
    travel 2.hours
    described_class.run
    expect(reports).to be_empty
  end

  it "records a draft paid between the fetch and the delete as paid" do
    checkout = queued(gid(6))
    fake.lose_delete_race = :paid

    described_class.run
    expect(checkout.reload.cleanup_status).to eq("paid")
  end

  it "leaves queued, and reports, a refused delete, another environment's draft and an unknown status" do
    refused = queued(gid(7))
    foreign = queued(gid(8), tags: ["makerepo_other_locker"])
    odd = queued(gid(9), status: "SOMETHING_NEW")
    fake.delete_user_errors = [{ "field" => "id", "message" => "locked" }]

    report = described_class.run
    expect(report.counts).to eq("unresolved" => 3)
    expect(report.unresolved).to contain_exactly(
      "checkout #{refused.id}: LockerRental::OrphanDraftRefused: Shopify did not delete the draft order: 1 user error(s) on id",
      "checkout #{foreign.id}: LockerRental::OrphanDraftRefused: the draft order is not a locker draft of this environment",
      "checkout #{odd.id}: LockerRental::OrphanDraftRefused: the draft order has the unknown status \"SOMETHING_NEW\""
    )
    expect(fake.deleted_ids).to eq([gid(7)])
    expect([refused, foreign, odd].map { |c| c.reload.cleanup_status }).to all(eq("pending"))
    expect(told(described_class::SUMMARY_MESSAGE))
      .to match([include(count: 3, payment_checkout_ids: [refused.id, foreign.id, odd.id],
                         queued_hours: { refused.id => 3, foreign.id => 3, odd.id => 3 })])
    expect(reports.size).to eq(1) # a refusal is in the summary, not reported on its own
  end

  it "logs Shopify's refusal of a delete against the checkout's rental" do
    checkout = queued(gid(7))
    fake.delete_user_errors = [{ "field" => "id", "message" => "Draft order is locked" }]
    logged = []
    allow(Rails.logger).to receive(:warn) { |line = nil, &block| logged << (line || block&.call).to_s }

    described_class.run
    expect(logged).to include("Shopify refused draft order delete (LockerRental #{checkout.reference_id}, " \
                             "draft #{gid(7)}): Draft order is locked")
  end

  it "tries a queued draft again only after the lease, then settles it" do
    checkout = queued(gid(10))
    fake.draft_id = gid(10)
    fake.status = 500

    described_class.run
    expect(checkout.reload).to have_attributes(cleanup_status: "pending", cleanup_attempted_at: Time.current)

    fake.status = 200
    fake.calls.clear
    travel PaymentCheckout::CLEANUP_LEASE - 1.second
    expect(described_class.run.counts).to eq({})
    expect(fake.calls).to be_empty

    travel 1.second
    expect(described_class.run.counts).to eq("deleted" => 1)
  end

  it "reports the first exception of each class once, with how the run left each checkout" do
    first = queued(gid(11))
    second = queued(gid(12))
    fake.on_query = ->(_query, _variables) { raise Errno::ECONNRESET }

    report = described_class.run
    expect(report.counts).to eq("unresolved" => 2)
    errors = reports.reject { |error, _| error.is_a?(described_class::Unresolved) }
    expect(errors).to match([[be_a(Errno::ECONNRESET), { handled: true, context: { payment_checkout_id: first.id, where: described_class.name } }]])
    expect(told(described_class::SUMMARY_MESSAGE).first[:payment_checkout_ids]).to eq([first.id, second.id])
  end

  it "skips a checkout another attempt claimed meanwhile, and records nothing twice" do
    taken = queued(gid(13))
    settled = queued(gid(14))
    fake.draft_id = gid(14)
    fake.on_query = lambda do |query, variables|
      next unless query.include?("getDraftOrder") || query.include?("draftOrderDelete")

      settled.record_cleanup("gone") if variables.dig(:input, :id) == gid(14)
    end
    allow_any_instance_of(PaymentCheckout).to receive(:claim_cleanup).and_wrap_original do |original, *args|
      original.receiver.id == taken.id ? false : original.call(*args)
    end

    report = described_class.run
    expect(report.counts).to eq({})
    expect(fake.calls.map { |c| c[:variables].dig(:input, :id) || c[:variables][:id] }.uniq).to eq([gid(14)])
    expect(settled.reload.cleanup_status).to eq("gone")
    expect(settled.reference.reload.shopify_draft_order_id).to eq(gid(14))
    expect(taken.reload.cleanup_attempted_at).to be_nil
  end

  it "takes only queued void checkouts, oldest first, at most BATCH a run" do
    stub_const("#{described_class}::BATCH", 1)
    first = queued(gid(15))
    second = queued(gid(16))
    fake.missing_ids.push(gid(15), gid(16))
    untouched = [queued(gid(17), cleanup: nil), queued(gid(18), cleanup: "deleted")]
    PaymentCheckout.create!(reference: create(:locker_rental), provider: "shopify", provider_id: gid(19))

    expect(described_class.run.counts).to eq("gone" => 1)
    expect([first, second].map { |c| c.reload.cleanup_status }).to eq(%w[gone pending])
    expect(described_class.run.counts).to eq("gone" => 1)
    expect(described_class.run.counts).to eq({})
    expect(untouched.map { |c| c.reload.cleanup_attempted_at }).to all(be_nil)
  end

  it "takes only locker checkouts by default, and only the given ones when a scope is passed" do
    locker = queued(gid(21))
    other = queued(gid(22))
    membership = PaymentCheckout.create!(reference: create(:membership), provider: "shopify", provider_id: gid(23),
                                         status: :void, cleanup_status: "pending", cleanup_queued_at: 3.hours.ago)
    fake.missing_ids.push(gid(21), gid(22), gid(23))

    expect(described_class.run(PaymentCheckout.where(id: locker.id)).counts).to eq("gone" => 1)
    expect(other.reload.cleanup_status).to eq("pending")
    expect(described_class.run.counts).to eq("gone" => 1)
    expect(membership.reload).to have_attributes(cleanup_status: "pending", cleanup_attempted_at: nil)
  end

  it "decides what is due, and stamps the attempt, by the time it is given" do
    checkout = queued(gid(24))
    checkout.update_column(:cleanup_attempted_at, 20.minutes.ago)
    fake.missing_ids << gid(24)
    later = 15.minutes.from_now

    expect(described_class.run.counts).to eq({})
    expect(described_class.run(now: later).counts).to eq("gone" => 1)
    expect(checkout.reload.cleanup_attempted_at).to eq(later)
  end

  it "takes the lowest checkout id first, whatever order the rows were written in" do
    stub_const("#{described_class}::BATCH", 1)
    low, high = reserve_ids(PaymentCheckout, 2)
    second = queued(gid(26), id: high) # written first, with the higher id
    first = queued(gid(25), id: low)
    fake.missing_ids.push(gid(25), gid(26))

    described_class.run
    expect([first, second].map { |c| c.reload.cleanup_status }).to eq(%w[gone pending])
  end

  describe "the run's report" do
    it "reports the first exception of each class, one report per class" do
      first = queued(gid(27))
      second = queued(gid(28))
      fake.on_query = lambda do |_query, variables|
        raise(variables[:id] == gid(27) ? Errno::ECONNRESET : Timeout::Error)
      end

      described_class.run
      errors = reports.reject { |error, _| error.is_a?(described_class::Unresolved) }
      expect(errors.map { |error, opts| [error.class, opts.dig(:context, :payment_checkout_id)] })
        .to eq([[Errno::ECONNRESET, first.id], [Timeout::Error, second.id]])
    end

    it "tells the checkouts left queued as a handled error, with why and the whole hours each has been queued" do
      checkout = queued(gid(29))
      checkout.update_column(:cleanup_queued_at, 3.hours.ago - 59.minutes)
      fake.draft_statuses[gid(29)] = "SOMETHING_NEW"

      described_class.run
      summary = reports.find { |error, _| error.message == described_class::SUMMARY_MESSAGE }
      expect(summary.last).to eq(handled: true, severity: :error, context: {
                                    count: 1, payment_checkout_ids: [checkout.id],
                                    unresolved: ["checkout #{checkout.id}: LockerRental::OrphanDraftRefused: " \
                                                 "the draft order has the unknown status \"SOMETHING_NEW\""],
                                    queued_hours: { checkout.id => 3 }
                                  })
    end

    it "names at most REPORTED_LIMIT checkouts, and counts them all" do
      stub_const("#{described_class}::REPORTED_LIMIT", 1)
      first = queued(gid(30), status: "SOMETHING_NEW")
      queued(gid(31), status: "SOMETHING_NEW")

      report = described_class.run
      expect(report.unresolved.size).to eq(2)
      context = told(described_class::SUMMARY_MESSAGE).first
      expect(context).to include(count: 2, payment_checkout_ids: [first.id], queued_hours: { first.id => 3 })
      expect(context[:unresolved]).to match([a_string_starting_with("checkout #{first.id}: ")])
    end
  end
end
