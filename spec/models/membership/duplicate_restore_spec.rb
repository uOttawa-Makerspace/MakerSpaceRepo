# frozen_string_literal: true

require "rails_helper"

# The unique index on pending memberships forbids the duplicates a closure is made for, so each example drops it
# inside its own transaction (rolled back with the example) and inserts the rows directly.
RSpec.describe Membership::DuplicateRestore, type: :model do
  let!(:fake) { stub_shopify_admin! }
  let(:tier) { create(:membership_tier) }
  let(:member) { create(:user, :regular_user) }
  let(:out) { StringIO.new }
  let(:restore) { described_class.new(out: out) }
  let(:note) do
    "restored rows are exactly as before, including for the stale checkout expiry; " \
      "the Shopify draft stays deleted and the next checkout for the row makes a new one"
  end

  before do
    ActiveRecord::Base.connection.remove_index(:memberships, name: Membership::DuplicateClosure::PENDING_UNIQUE_INDEX,
                                                             if_exists: true)
  end

  def pending(age: 1.day, draft: :next)
    @draft_seq = @draft_seq.to_i + 1
    gid = draft == :next ? "gid://shopify/DraftOrder/#{@draft_seq}" : draft
    row = { user_id: member.id, membership_tier_id: tier.id, status: "pending", shopify_draft_order_id: gid,
            created_at: age.ago, updated_at: age.ago }
    id = Membership.insert_all!([row]).rows.flatten.first
    Membership.find(id)
  end

  # Closes `extras` in favour of `kept`; returns their closures, by id.
  def close!(kept, *extras)
    extras.each { |extra| expect(extra.close_as_duplicate_of(kept)).to eq(:closed) }
    Membership::DuplicateClosure.order(:id).to_a
  end

  def rows = Membership.order(:id).map(&:attributes)

  def line(closure, state)
    "membership #{closure.membership_id} (closed #{closure.closed_at.utc.iso8601}, " \
      "kept #{closure.kept_membership_id}, " \
      "draft #{closure.shopify_draft_order_id || "none"}) back to pending: #{state}\n"
  end

  describe "the closures it reads" do
    it "hold the closures not restored yet, by id" do
      kept = pending(age: 3.days)
      first = pending(age: 2.days)
      second = pending
      restored, open = close!(kept, first, second)
      restored.restore

      expect(described_class.new.closures.map(&:membership)).to eq([second])
      expect(described_class.new.count).to eq(1)
      expect(open.membership).to eq(second)
    end

    it "lists the closures by id, whatever order the database keeps them in" do
      kept = pending(age: 3.days)
      first, second = close!(kept, pending(age: 2.days), pending)
      Membership::DuplicateClosure.where(id: first.id).update_all(previous_status: "pending")

      expect(restore.closures.map(&:id)).to eq([first.id, second.id])
      restore.list
      expect(out.string.lines.size).to eq(3)
    end

    it "keeps the closures it read first" do
      kept = pending(age: 2.days)
      first = pending(age: 2.days)
      close!(kept, first)
      listed = restore.closures
      close!(kept, pending)

      expect(restore.closures).to equal(listed)
      expect(restore.closures.map(&:membership)).to eq([first])
    end
  end

  describe "#list" do
    it "says so when there is nothing to restore" do
      restore.list

      expect(out.string).to eq("no closed duplicate membership to restore\n")
    end

    it "lists each closure with what a restore would do, changing nothing" do
      kept = pending(age: 3.days)
      undrafted = pending(age: 2.days, draft: nil)
      changed = pending
      first, second = close!(kept, undrafted, changed)
      Membership.where(id: changed.id).update_all(status: "paid")
      before = rows

      restore.list

      expect(out.string).to eq(line(first, "restorable") + line(second, "changed") + "2 to look at; #{note}\n")
      expect(rows).to eq(before)
    end
  end

  describe "#apply!" do
    it "puts every closed row back exactly as before, printing each outcome and returning them counted" do
      kept = pending(age: 3.days)
      extras = [pending(age: 2.days), pending]
      original = rows
      closures = close!(kept, *extras)

      expect(restore.apply!(max_restores: 2)).to eq(restored: 2)

      expect(out.string).to eq(closures.map { |c| line(c, "restored") }.join + "outcomes: restored 2; #{note}\n")
      expect(rows).to eq(original)
      expect(Membership::DuplicateClosure.unrestored).to be_empty
    end

    it "restores as many closures as the cap allows, but refuses one more, changing nothing" do
      kept = pending(age: 3.days)
      close!(kept, pending(age: 2.days), pending)
      closed = rows

      expect { restore.apply!(max_restores: 1) }
        .to raise_error(described_class::TooMany, "2 closures would be restored, more than 1")
      expect(rows).to eq(closed)
      expect(out.string).to be_empty

      expect(restore.apply!(max_restores: 2)).to eq(restored: 2)
    end

    it "counts each outcome apart" do
      kept = pending(age: 3.days)
      restorable = pending(age: 2.days)
      changed = pending
      close!(kept, restorable, changed)
      Membership.where(id: changed.id).update_all(status: "paid")

      expect(restore.apply!(max_restores: 2)).to eq(restored: 1, changed: 1)
      expect(out.string.lines.last).to eq("outcomes: restored 1, changed 1; #{note}\n")
      expect([restorable.reload.status, changed.reload.status]).to eq(%w[pending paid])
    end

    it "says 'none' when there is nothing to restore, and changes nothing on a second run" do
      kept = pending(age: 2.days)
      close!(kept, pending)
      described_class.new(out: StringIO.new).apply!(max_restores: 1)
      restored = rows

      expect(restore.apply!(max_restores: 0)).to eq({})
      expect(out.string).to eq("outcomes: none; #{note}\n")
      expect(rows).to eq(restored)
    end
  end

  it "writes to standard output by default" do
    expect { described_class.new.list }.to output(/no closed duplicate membership to restore/).to_stdout
  end
end
