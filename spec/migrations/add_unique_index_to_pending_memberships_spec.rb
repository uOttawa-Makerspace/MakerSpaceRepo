# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261116120000_add_unique_index_to_pending_memberships")

# CREATE INDEX CONCURRENTLY cannot run in a transaction, so this spec runs outside the transactional wrapper.
# It drops the index to create duplicates, rebuilds it afterwards and removes the rows it made.
RSpec.describe AddUniqueIndexToPendingMemberships do
  self.use_transactional_tests = false

  let(:conn) { ActiveRecord::Base.connection }
  let(:index) { described_class::INDEX_NAME }
  let!(:user) { create(:user) }
  let!(:tier) { create(:membership_tier) }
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

  def insert(status: "pending", tier_id: tier.id)
    Membership.insert_all!([{ user_id: user.id, membership_tier_id: tier_id, status: status,
                              created_at: Time.current, updated_at: Time.current }]).rows.flatten.first
  end

  def rows = conn.select_rows("SELECT * FROM memberships WHERE user_id = #{user.id} ORDER BY id")

  it "refuses while a member and tier hold more than one pending row, naming the ids and the task, and changes nothing" do
    ids = [insert, insert]
    insert(status: "failed")
    before_rows = rows

    expect { migrate }.to raise_error(UniqueIndexGuard::DuplicatesFound,
                                      /memberships:pending_duplicates\[apply\].*user_id=#{user.id}, membership_tier_id=#{tier.id} -> ids #{ids.join(',')}\b/m)

    expect(found).to be_nil
    expect(rows).to eq(before_rows)
  end

  context "on clean data" do
    before do
      insert
      insert(status: "failed")
      insert(status: "paid")
      insert(tier_id: other_tier.id)
      migrate
    end

    it "builds a valid partial unique index on pending rows" do
      expect(found).to have_attributes(unique: true, columns: %w[user_id membership_tier_id], where: "((status)::text = 'pending'::text)")
      expect(found).to be_valid
    end

    it "refuses a second pending row for the pair but allows closed rows" do
      expect { insert }.to raise_error(ActiveRecord::RecordNotUnique)
      expect { insert(status: "expired") }.not_to raise_error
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
