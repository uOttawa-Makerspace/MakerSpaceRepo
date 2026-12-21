# frozen_string_literal: true

require "rails_helper"

# The unique index on pending memberships forbids the duplicates this cleanup exists for, so each example drops it
# inside its own transaction (rolled back with the example) and inserts the rows directly.
RSpec.describe Membership::DuplicateCleanup, type: :model do
  include ActiveSupport::Testing::TimeHelpers

  let!(:fake) { stub_shopify_admin! }
  let(:tier) { create(:membership_tier) }
  let(:other_tier) { create(:membership_tier, title_en: "Other tier") }
  let(:member) { create(:user, :regular_user) }
  let(:out) { StringIO.new }
  let(:cleanup) { described_class.new(out: out) }

  before do
    ActiveRecord::Base.connection.remove_index(:memberships, name: Membership::DuplicateClosure::PENDING_UNIQUE_INDEX,
                                                             if_exists: true)
  end

  # A pending membership last touched `age` ago, with a draft id unless `draft` is nil.
  def pending(tier_for: tier, age: 1.day, draft: :next)
    @draft_seq = @draft_seq.to_i + 1
    gid = draft == :next ? "gid://shopify/DraftOrder/#{@draft_seq}" : draft
    row = { user_id: member.id, membership_tier_id: tier_for.id, status: "pending", shopify_draft_order_id: gid,
            created_at: age.ago, updated_at: age.ago }
    id = Membership.insert_all!([row]).rows.flatten.first
    Membership.find(id)
  end

  def states = Membership.order(:id).pluck(:id, :status, :shopify_draft_order_id, :updated_at)

  describe "#pairs" do
    it "keeps the row checkout serves and lists the others of the pair as extras, by id" do
      kept = pending(age: 3.days)
      first_extra = pending(age: 2.days)
      second_extra = pending

      pair = cleanup.pairs.sole

      expect(pair).to have_attributes(user_id: member.id, tier_id: tier.id,
                                      ids: [kept, first_extra, second_extra].map(&:id), kept: kept,
                                      extras: [first_extra, second_extra], missing: [])
    end

    it "lists the extras by id, whatever order the database keeps them in" do
      pending(age: 3.days)
      first_extra = pending(age: 2.days)
      second_extra = pending
      Membership.where(id: first_extra.id).update_all("shopify_draft_order_id = shopify_draft_order_id")

      expect(cleanup.pairs.sole.extras).to eq([first_extra, second_extra])
    end

    it "keeps no row and closes none when no listed row is pending any more" do
      rows = [pending, pending]
      Membership.where(id: rows.map(&:id)).update_all(status: "expired")
      allow(Membership).to receive(:pending_duplicates).and_return([[member.id, tier.id, rows.map(&:id)]])

      expect(cleanup.pairs.sole).to have_attributes(kept: nil, extras: [], missing: [])
    end

    it "names the listed ids that no longer exist as missing" do
      kept = pending
      extra = pending
      allow(Membership).to receive(:pending_duplicates).and_return([[member.id, tier.id, [kept.id, extra.id, -1]]])

      expect(cleanup.pairs.sole).to have_attributes(kept: kept, extras: [extra], missing: [-1])
    end

    it "keeps the pairs it read first, so apply closes what was listed" do
      pending
      pending
      listed = cleanup.pairs
      pending(tier_for: other_tier)
      pending(tier_for: other_tier)

      expect(cleanup.pairs).to equal(listed)
      expect(cleanup.extra_count).to eq(1)
    end
  end

  describe "#extra_count" do
    it "counts the extra rows of every pair" do
      pending
      pending
      pending
      pending(tier_for: other_tier)
      pending(tier_for: other_tier)

      expect(cleanup.extra_count).to eq(3)
    end
  end

  describe "#list" do
    it "says so when no pair has more than one pending membership" do
      pending

      cleanup.list

      expect(out.string).to eq("no member and tier pair has more than one pending membership\n")
    end

    it "lists each row with its role, dates and draft, then the totals, changing nothing" do
      freeze_time do
        kept = pending(age: 2.days)
        extra = pending(draft: nil)
        before = states

        cleanup.list

        expect(out.string).to eq(
          "user #{member.id}, tier #{tier.id}: 2 pending (ids #{kept.id}, #{extra.id})\n" \
          "  membership #{kept.id} keep (the row checkout serves: oldest pending) created #{2.days.ago.utc.iso8601} " \
          "updated #{2.days.ago.utc.iso8601} draft #{kept.shopify_draft_order_id}\n" \
          "  membership #{extra.id} close created #{1.day.ago.utc.iso8601} " \
          "updated #{1.day.ago.utc.iso8601} draft none\n" \
          "1 pair, 2 pending memberships, 1 extra row to close\n"
        )
        expect(states).to eq(before)
        expect(fake.calls).to be_empty
      end
    end

    it "counts in the plural over several pairs" do
      3.times { pending }
      2.times { pending(tier_for: other_tier) }

      cleanup.list

      expect(out.string.lines.last).to eq("2 pairs, 5 pending memberships, 3 extra rows to close\n")
    end

    it "lists a missing row as skipped and a pair with no kept row without a keep line" do
      rows = [pending, pending]
      Membership.where(id: rows.first.id).update_all(status: "expired")
      Membership.where(id: rows.last.id).delete_all
      allow(Membership).to receive(:pending_duplicates).and_return([[member.id, tier.id, rows.map(&:id)]])

      cleanup.list

      expect(out.string).to eq("user #{member.id}, tier #{tier.id}: 2 pending (ids #{rows.map(&:id).join(", ")})\n" \
                               "  membership #{rows.last.id} no longer exists: skipped\n" \
                               "1 pair, 2 pending memberships, 0 extra rows to close\n")
    end
  end

  describe "#apply!" do
    it "closes every extra row, prints each outcome and returns the outcomes counted" do
      kept = pending(age: 2.days)
      extra = pending
      undrafted = pending(draft: nil)

      expect(cleanup.apply!(max_closes: 2)).to eq(closed: 2)

      expect(out.string).to eq("  membership #{extra.id} closed draft #{extra.shopify_draft_order_id}\n" \
                               "  membership #{undrafted.id} closed draft none\n" \
                               "outcomes: closed 2\n")
      expect(fake.deleted_ids).to eq([extra.shopify_draft_order_id])
      expect(Membership.where(id: [extra.id, undrafted.id]).pluck(:status)).to eq(%w[failed failed])
      expect(kept.reload).to be_pending
    end

    it "closes as many rows as the cap allows, but refuses one more, changing nothing" do
      pending
      pending
      pending
      before = states

      expect { cleanup.apply!(max_closes: 1) }
        .to raise_error(described_class::TooMany, "2 extra rows would be closed, more than 1")
      expect(states).to eq(before)
      expect(fake.calls).to be_empty
      expect(out.string).to be_empty

      expect(cleanup.apply!(max_closes: 2)).to eq(closed: 2)
    end

    it "says 'none' and returns no outcomes when there is nothing to close" do
      expect(cleanup.apply!(max_closes: 0)).to eq({})
      expect(out.string).to eq("outcomes: none\n")
    end

    it "counts each outcome apart" do
      pending
      closed = pending
      open = pending
      refusal = [{ "field" => "id", "message" => "not deletable" }]
      fake.on_query = lambda do |query, variables|
        next unless query.include?("draftOrderDelete")

        fake.delete_user_errors = variables.dig(:input, :id) == open.shopify_draft_order_id ? refusal : []
      end

      expect(cleanup.apply!(max_closes: 2)).to eq(closed: 1, open: 1)
      expect(out.string.lines.last).to eq("outcomes: closed 1, open 1\n")
      expect([closed.reload.status, open.reload.status]).to eq(%w[failed pending])
    end

    it "stops at the first paid draft, leaving that row pending and the rows after it untouched" do
      pending
      paid = pending
      after = pending
      fake.draft_statuses[paid.shopify_draft_order_id] = "COMPLETED"

      expect { cleanup.apply!(max_closes: 2) }
        .to raise_error(described_class::DraftPaid,
                        "membership #{paid.id}: draft #{paid.shopify_draft_order_id} is paid; stopped")

      expect(out.string).to eq("  membership #{paid.id} paid draft #{paid.shopify_draft_order_id}\n")
      expect([paid.reload.status, after.reload.status]).to eq(%w[pending pending])
      asked_about = fake.calls.map { |call| call[:variables][:id] || call[:variables].dig(:input, :id) }
      expect(asked_about.uniq).to eq([paid.shopify_draft_order_id])
    end

    it "changes nothing when run a second time" do
      pending
      pending
      cleanup.apply!(max_closes: 1)
      after_first = states
      calls = fake.calls.size

      expect(described_class.new(out: out).apply!(max_closes: 1)).to eq({})
      expect(states).to eq(after_first)
      expect(fake.calls.size).to eq(calls)
      expect(Membership::DuplicateClosure.count).to eq(1)
    end
  end

  it "writes to standard output by default" do
    pending

    expect { described_class.new.list }.to output(/no member and tier pair/).to_stdout
  end
end
