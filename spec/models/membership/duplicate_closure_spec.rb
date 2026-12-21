# frozen_string_literal: true

require "rails_helper"

# The unique index on pending memberships forbids the duplicates a closure is made for, so each example drops it
# inside its own transaction (rolled back with the example) and inserts the rows directly.
RSpec.describe Membership::DuplicateClosure, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let!(:fake) { stub_shopify_admin! }
  let(:tier) { create(:membership_tier) }
  let(:member) { create(:user, :regular_user) }
  let(:conn) { ActiveRecord::Base.connection }
  # Dropped before the rows below are made.
  before { conn.remove_index(:memberships, name: described_class::PENDING_UNIQUE_INDEX, if_exists: true) }

  let!(:kept) { pending(age: 2.days) }
  let!(:extra) { pending }

  def pending(user: member, tier_for: tier, age: 1.day)
    @draft_seq = @draft_seq.to_i + 1
    id = Membership.insert_all!([{ user_id: user.id, membership_tier_id: tier_for.id, status: "pending",
                                   shopify_draft_order_id: "gid://shopify/DraftOrder/#{@draft_seq}",
                                   created_at: age.ago, updated_at: age.ago }]).rows.flatten.first
    Membership.find(id)
  end

  def add_pending_index!
    conn.add_index(:memberships, %i[user_id membership_tier_id],
                   name: described_class::PENDING_UNIQUE_INDEX, unique: true, where: "status = 'pending'")
  end

  def close_extra!
    expect(extra.close_as_duplicate_of(kept)).to eq(:closed)
    described_class.where(membership_id: extra.id).order(:id).last
  end

  def row(membership) = Membership.find(membership.id).attributes

  describe "#restore" do
    it "puts the closed row back exactly as it was before the closure and records when" do
      original = row(extra)
      closure = close_extra!

      freeze_time do
        expect(closure.restore).to eq(:restored)
        expect(closure.reload.restored_at).to eq(Time.current)
      end
      expect(row(extra)).to eq(original)
      expect(kept.reload).to be_pending
    end

    it "changes nothing when asked again" do
      closure = close_extra!
      closure.restore
      restored = row(extra)

      expect(closure.restore).to eq(:already)
      expect(row(extra)).to eq(restored)
    end

    it "refuses a row whose status changed since the closure" do
      closure = close_extra!
      Membership.where(id: extra.id).update_all(status: "paid")

      expect(closure.restore).to eq(:changed)
      expect(extra.reload).to be_paid
      expect(closure.reload.restored_at).to be_nil
    end

    it "refuses a row whose draft changed since the closure" do
      closure = close_extra!
      Membership.where(id: extra.id).update_all(shopify_draft_order_id: "gid://shopify/DraftOrder/other")

      expect(closure.restore).to eq(:changed)
      expect(extra.reload).to be_failed
    end

    it "refuses a row updated since the closure" do
      closure = close_extra!
      Membership.where(id: extra.id).update_all(updated_at: 1.minute.from_now)

      expect(closure.restore).to eq(:changed)
      expect(extra.reload).to be_failed
    end

    it "refuses a row changed after the check, under the lock, changing nothing" do
      closure = close_extra!
      allow(closure).to receive(:restorable_state).and_wrap_original do |original|
        original.call.tap { Membership.where(id: extra.id).update_all(updated_at: 1.minute.from_now) }
      end

      expect(closure.restore).to eq(:changed)
      expect(extra.reload).to be_failed
      expect(closure.reload.restored_at).to be_nil
    end

    it "is blocked by another pending row of the member and tier once the unique index exists" do
      closure = close_extra!
      add_pending_index!
      closed = row(extra)

      expect(closure.restore).to eq(:blocked)
      expect(row(extra)).to eq(closed)
      expect(closure.reload.restored_at).to be_nil
    end

    it "is not blocked by the other pending row before the unique index exists" do
      closure = close_extra!

      expect(closure.restore).to eq(:restored)
      expect(Membership.pending.where(user: member, membership_tier: tier).count).to eq(2)
    end

    it "is not blocked by a pending row of another member or of another tier" do
      closure = close_extra!
      Membership.where(id: kept.id).update_all(status: "expired")
      pending(user: create(:user, :regular_user))
      pending(tier_for: create(:membership_tier, title_en: "Other tier"))
      add_pending_index!

      expect(closure.restore).to eq(:restored)
      expect(extra.reload).to be_pending
    end

    it "refuses a changed row even when another closed row of the member looks the same" do
      freeze_time do
        twin = pending
        Membership.where(id: [extra.id, twin.id]).update_all(shopify_draft_order_id: nil)
        extra.reload
        closure = close_extra!
        expect(Membership.find(twin.id).close_as_duplicate_of(kept)).to eq(:closed)
        Membership.where(id: extra.id).update_all(status: "paid")

        expect(closure.restore).to eq(:changed)
        expect(twin.reload).to be_failed
      end
    end

    it "reports a row deleted with its member as gone, keeping the record" do
      closure = close_extra!
      Membership.where(id: extra.id).delete_all

      expect(described_class.find(closure.id).restore).to eq(:gone)
      expect(closure.reload.restored_at).to be_nil
    end

    it "answers :already for a restored closure even once its row is gone" do
      closure = close_extra!
      closure.restore
      Membership.where(id: extra.id).delete_all

      expect(described_class.find(closure.id).restore).to eq(:already)
    end
  end

  describe "#restorable_state" do
    it "is :already for a restored closure, before anything else" do
      closure = close_extra!
      closure.restore
      Membership.where(id: extra.id).delete_all

      expect(described_class.find(closure.id).restorable_state).to eq(:already)
    end

    it "is :gone for a closure whose row no longer exists" do
      closure = close_extra!
      Membership.where(id: extra.id).delete_all

      expect(described_class.find(closure.id).restorable_state).to eq(:gone)
    end

    it "is :blocked when another pending row holds the member and tier under the unique index" do
      closure = close_extra!
      add_pending_index!

      expect(closure.restorable_state).to eq(:blocked)
    end

    it "is :restorable for a closed row nothing has touched, and changes nothing" do
      closure = close_extra!
      closed = row(extra)

      expect(closure.restorable_state).to eq(:restorable)
      expect(row(extra)).to eq(closed)
    end

    it "is :changed before :blocked for a row both changed and blocked" do
      closure = close_extra!
      Membership.where(id: extra.id).update_all(status: "paid")
      add_pending_index!

      expect(closure.restorable_state).to eq(:changed)
    end
  end

  describe ".unrestored" do
    it "holds only the closures not restored yet" do
      restored = close_extra!
      restored.restore
      again = close_extra!

      expect(described_class.unrestored).to eq([again])
    end
  end
end
