# frozen_string_literal: true

require "rails_helper"

# The unique index on pending memberships forbids the duplicates this rule exists for, so each example drops it
# inside its own transaction (rolled back with the example) and inserts the rows directly.
RSpec.describe Membership::Deduplication, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let!(:fake) { stub_shopify_admin! }
  let(:tier) { create(:membership_tier) }
  let(:other_tier) { create(:membership_tier, title_en: "Other tier") }
  let(:member) { create(:user, :regular_user) }
  let(:other_member) { create(:user, :regular_user) }

  before do
    ActiveRecord::Base.connection.remove_index(:memberships, name: Membership::DuplicateClosure::PENDING_UNIQUE_INDEX,
                                                             if_exists: true)
  end

  def pending(user: member, tier_for: tier, age: 1.day, draft: :next, status: "pending")
    @draft_seq = @draft_seq.to_i + 1
    gid = draft == :next ? "gid://shopify/DraftOrder/#{@draft_seq}" : draft
    row = { user_id: user.id, membership_tier_id: tier_for.id, status: status, shopify_draft_order_id: gid,
            created_at: age.ago, updated_at: age.ago }
    id = Membership.insert_all!([row]).rows.flatten.first
    Membership.find(id)
  end

  def row(membership) = Membership.find(membership.id).attributes

  # Changes the row the moment Shopify is asked to delete its draft, as a member buying again would.
  def while_deleting(membership, **columns)
    fake.on_query = lambda do |query, _|
      Membership.where(id: membership.id).update_all(columns) if query.include?("draftOrderDelete")
    end
  end

  describe ".pending_duplicates" do
    it "lists each member and tier pair with more than one pending row, ordered, with the ids ascending" do
      second_member_rows = [pending(user: other_member), pending(user: other_member)]
      other_tier_rows = [pending(tier_for: other_tier), pending(tier_for: other_tier)]
      tier_rows = [pending, pending, pending]
      pending(user: other_member, tier_for: other_tier)
      pending(status: "failed")
      pending(tier_for: other_tier, status: "expired")

      first, second = [member, other_member].sort_by(&:id)
      by_user = { member.id => [[tier.id, tier_rows], [other_tier.id, other_tier_rows]],
                  other_member.id => [[tier.id, second_member_rows]] }
      expected = [first, second].flat_map do |user|
        by_user.fetch(user.id).sort_by(&:first).map { |tier_id, rows| [user.id, tier_id, rows.map(&:id)] }
      end

      expect(Membership.pending_duplicates).to eq(expected)
    end

    it "is empty when every pair has at most one pending row" do
      pending
      pending(status: "paid")
      pending(tier_for: other_tier)

      expect(Membership.pending_duplicates).to eq([])
    end
  end

  describe ".pending_conflicts" do
    it "lists the other member's pending rows for the tiers the member also has pending, by id" do
      pending
      conflicts = [pending(user: other_member), pending(user: other_member)]
      pending(user: other_member, tier_for: other_tier)
      pending(user: other_member, status: "failed")
      pending(user: member, tier_for: create(:membership_tier, title_en: "Third tier"), status: "paid")

      expect(Membership.pending_conflicts(member, other_member).to_a).to eq(conflicts)
    end

    it "lists none for a tier the member holds only a closed row for" do
      pending(status: "expired")
      pending(user: other_member)

      expect(Membership.pending_conflicts(member, other_member)).to be_empty
    end
  end

  describe "#close_as_duplicate_of" do
    let!(:kept) { pending(age: 2.days) }

    it "closes the draft, marks the row failed and records what it was, keeping the other row" do
      extra = pending
      seen = extra.updated_at

      freeze_time do
        expect(extra.close_as_duplicate_of(kept)).to eq(:closed)

        expect(fake.deleted_ids).to eq([extra.shopify_draft_order_id])
        expect(extra.reload).to have_attributes(status: "failed", updated_at: Time.current)
        expect(Membership::DuplicateClosure.sole).to have_attributes(
          membership_id: extra.id, kept_membership_id: kept.id, shopify_draft_order_id: extra.shopify_draft_order_id,
          previous_status: "pending", previous_updated_at: seen, marked_updated_at: Time.current, restored_at: nil
        )
      end
      expect(kept.reload).to be_pending
      expect(Membership.count).to eq(2)
    end

    it "closes a row with no draft without calling Shopify" do
      kept.update_columns(shopify_draft_order_id: nil)
      extra = pending(draft: nil)

      expect(extra.close_as_duplicate_of(kept)).to eq(:closed)
      expect(fake.calls).to be_empty
      expect(Membership::DuplicateClosure.sole.shopify_draft_order_id).to be_nil
    end

    it "marks a row whose draft is already gone from Shopify" do
      extra = pending
      fake.missing_ids << extra.shopify_draft_order_id

      expect(extra.close_as_duplicate_of(kept)).to eq(:closed)
      expect(fake.deleted_ids).to be_empty
    end

    it "changes nothing when the draft is paid" do
      extra = pending
      fake.draft_statuses[extra.shopify_draft_order_id] = "COMPLETED"
      before = row(extra)

      expect(extra.close_as_duplicate_of(kept)).to eq(:paid)
      expect(row(extra)).to eq(before)
      expect(fake.deleted_ids).to be_empty
      expect(Membership::DuplicateClosure.count).to eq(0)
    end

    it "changes nothing when Shopify keeps the draft payable" do
      extra = pending
      fake.delete_user_errors = [{ "field" => "id", "message" => "not deletable" }]
      before = row(extra)

      expect(extra.close_as_duplicate_of(kept)).to eq(:open)
      expect(row(extra)).to eq(before)
      expect(Membership::DuplicateClosure.count).to eq(0)
    end

    it "changes nothing when the draft is paid while Shopify is asked to delete it" do
      extra = pending
      fake.lose_delete_race = :paid

      expect(extra.close_as_duplicate_of(kept)).to eq(:paid)
      expect(extra.reload).to be_pending
    end

    it "leaves the row as it is when it changes while its draft is closed" do
      extra = pending
      while_deleting(extra, updated_at: Time.current)

      expect(extra.close_as_duplicate_of(kept)).to eq(:changed)
      expect(extra.reload).to be_pending
      expect(Membership::DuplicateClosure.count).to eq(0)
    end

    shared_examples "leaves both rows alone" do
      it "answers :changed, calling no outside service" do
        kept_before = row(kept)
        extra_before = row(extra)

        expect(outcome).to eq(:changed)
        expect(fake.calls).to be_empty
        expect([row(kept), row(extra)]).to eq([kept_before, extra_before])
        expect(Membership::DuplicateClosure.count).to eq(0)
      end
    end

    context "in favour of itself" do
      let(:extra) { kept }
      let(:outcome) { kept.close_as_duplicate_of(kept) }

      it_behaves_like "leaves both rows alone"
    end

    context "in favour of a row of another tier" do
      let(:extra) { pending(tier_for: other_tier) }
      let(:outcome) { extra.close_as_duplicate_of(kept) }

      it_behaves_like "leaves both rows alone"
    end

    context "in favour of another member's row the caller does not allow" do
      let(:extra) { pending(user: other_member) }
      let(:outcome) { extra.close_as_duplicate_of(kept, allowed_user_ids: [other_member.id]) }

      it_behaves_like "leaves both rows alone"
    end

    context "for another member's row the caller does not allow, in favour of an allowed row" do
      let(:extra) { pending(user: other_member) }
      let(:outcome) { extra.close_as_duplicate_of(kept, allowed_user_ids: [member.id]) }

      it_behaves_like "leaves both rows alone"
    end

    context "in favour of a row that is no longer pending, when its member has none" do
      let(:extra) { pending(user: other_member) }
      let(:outcome) do
        Membership.where(id: kept.id).update_all(status: "paid")
        extra.close_as_duplicate_of(kept, allowed_user_ids: [member.id, other_member.id])
      end

      it "answers :changed, calling no outside service" do
        expect(outcome).to eq(:changed)
        expect(fake.calls).to be_empty
        expect(extra.reload).to be_pending
      end
    end

    it "closes a row whose blank draft id another row also holds" do
      kept.update_columns(shopify_draft_order_id: "")
      extra = pending(draft: "")

      expect(extra.close_as_duplicate_of(kept)).to eq(:closed)
      expect(fake.calls).to be_empty
    end

    it "leaves the row as it is when its draft changes while the old one is closed" do
      extra = pending
      while_deleting(extra, shopify_draft_order_id: "gid://shopify/DraftOrder/new")

      expect(extra.close_as_duplicate_of(kept)).to eq(:changed)
      expect(extra.reload).to be_pending
      expect(Membership::DuplicateClosure.count).to eq(0)
    end

    context "in favour of another member's row by default" do
      let(:extra) { pending(user: other_member) }
      let(:outcome) { extra.close_as_duplicate_of(kept) }

      it_behaves_like "leaves both rows alone"
    end

    context "in favour of a row checkout does not serve (not the oldest pending)" do
      let(:extra) { pending }
      let(:outcome) { extra.close_as_duplicate_of(pending) }

      it_behaves_like "leaves both rows alone"
    end

    context "when the row changed since it was read" do
      let(:extra) { pending.tap { |m| Membership.where(id: m.id).update_all(updated_at: Time.current) } }
      let(:outcome) { extra.close_as_duplicate_of(kept) }

      it_behaves_like "leaves both rows alone"
    end

    context "when the row's draft changed since it was read" do
      let(:extra) { pending.tap { |m| Membership.where(id: m.id).update_all(shopify_draft_order_id: "gid://x/9") } }
      let(:outcome) { extra.close_as_duplicate_of(kept) }

      it_behaves_like "leaves both rows alone"
    end

    context "when the row is no longer pending" do
      let(:extra) { pending.tap { |m| Membership.where(id: m.id).update_all(status: "expired") } }
      let(:outcome) { extra.close_as_duplicate_of(kept) }

      it_behaves_like "leaves both rows alone"
    end

    context "when another member's closed row holds its draft" do
      let(:extra) { pending.tap { |m| pending(user: other_member, draft: m.shopify_draft_order_id, status: "paid") } }
      let(:outcome) { extra.close_as_duplicate_of(kept) }

      it_behaves_like "leaves both rows alone"
    end

    it "closes another member's row when the caller allows both accounts" do
      extra = pending(user: other_member)

      expect(extra.close_as_duplicate_of(kept, allowed_user_ids: [member.id, other_member.id])).to eq(:closed)
      expect(extra.reload).to be_failed
    end

    it "is safe to run twice: the second call changes nothing" do
      extra = pending
      extra.close_as_duplicate_of(kept)
      closed = row(extra)
      calls = fake.calls.size

      expect(Membership.find(extra.id).close_as_duplicate_of(kept)).to eq(:changed)
      expect(row(extra)).to eq(closed)
      expect(fake.calls.size).to eq(calls)
      expect(Membership::DuplicateClosure.count).to eq(1)
    end
  end
end
