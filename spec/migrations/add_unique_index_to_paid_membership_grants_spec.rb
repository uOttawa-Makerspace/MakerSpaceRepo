# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117080000_add_unique_index_to_paid_membership_grants")

# CREATE INDEX CONCURRENTLY cannot run in a transaction, so this spec runs outside the transactional wrapper.
# It drops the index to create duplicates, rebuilds it afterwards and removes the rows it made.
RSpec.describe AddUniqueIndexToPaidMembershipGrants do
  self.use_transactional_tests = false

  let(:conn) { ActiveRecord::Base.connection }
  let(:index) { described_class::INDEX_NAME }
  let(:semester_end) { Time.zone.parse("2026-12-31 23:59:59.999999") }
  let!(:user) { create(:user) }
  let!(:tier) { create(:membership_tier, title_en: "Faculty membership") }
  let!(:other_tier) { create(:membership_tier, title_en: "Other tier") }

  before { conn.execute("DROP INDEX IF EXISTS #{index}") }

  after do
    Membership.where(user_id: user.id).delete_all
    MembershipTier.where(id: [tier.id, other_tier.id]).delete_all
    User.unscoped.where(id: user.id).delete_all
    migrate(:up) unless found
  end

  def found = conn.indexes(:memberships).find { |i| i.name == index }

  def migrate(direction = :up)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def insert(status: "paid", tier_id: tier.id, end_date: semester_end, draft: nil)
    Membership.insert_all!([{ user_id: user.id, membership_tier_id: tier_id, status: status, end_date: end_date,
                              start_date: Time.current, shopify_draft_order_id: draft,
                              created_at: Time.current, updated_at: Time.current }]).rows.flatten.first
  end

  def rows = conn.select_rows("SELECT * FROM memberships WHERE user_id = #{user.id} ORDER BY id")

  it "refuses while a member holds two paid grants of a tier with the same end date, naming the ids, and changes nothing" do
    ids = [insert, insert]
    insert(status: "revoked")
    before_rows = rows

    expect { migrate }.to raise_error(UniqueIndexGuard::DuplicatesFound,
                                      /Nothing was changed.*user_id=#{user.id}, membership_tier_id=#{tier.id}, end_date=.* -> ids #{ids.join(',')}\b/m)

    expect(found).to be_nil
    expect(rows).to eq(before_rows)
  end

  context "on clean data" do
    before do
      insert
      insert(status: "revoked")
      insert(end_date: semester_end + 121.days)
      insert(tier_id: other_tier.id)
      migrate
    end

    it "builds a valid partial unique index on paid grants" do
      expect(found).to have_attributes(unique: true, columns: %w[user_id membership_tier_id end_date])
      expect(found.where).to include("'paid'", "shopify_draft_order_id IS NULL")
      expect(found).to be_valid
    end

    it "refuses a second paid grant for the key but allows revoked rows and Shopify purchases with the same key" do
      expect { insert }.to raise_error(ActiveRecord::RecordNotUnique)
      expect { insert(status: "revoked") }.not_to raise_error
      expect { insert(draft: "gid://shopify/DraftOrder/1") }.not_to raise_error
      expect { insert(draft: "gid://shopify/DraftOrder/2") }.not_to raise_error
    end

    it "removes the index on down, keeping every row, and builds it again on up" do
      before_rows = rows
      migrate(:down)
      expect(found).to be_nil
      expect(rows).to eq(before_rows)

      migrate(:up)
      expect(found).to be_valid
    end
  end
end
