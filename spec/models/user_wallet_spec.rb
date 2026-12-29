# frozen_string_literal: true

require "rails_helper"

# The CC balance is the sum of the user's cc_moneys (get_total_cc). The users.wallet column is
# kept with its last stored values but is no longer written; the JSON `wallet` key sends the balance.
RSpec.describe User, "wallet", type: :model,
  mutant_expression: ["User", "User#serializable_hash"] do
  let(:user) { create(:user, :regular_user) }

  it "has a column default of 0 (the factory seeds 1000)" do
    expect(User.column_defaults["wallet"]).to eq(0)
  end

  it "serializes wallet as the cc_moneys sum, in the column's place, whatever the stored value" do
    CcMoney.create!(user: user, cc: 70)
    CcMoney.create!(user: user, cc: -20)
    user.update_columns(wallet: 999)
    user.reload
    hash = user.serializable_hash
    expect(hash["wallet"]).to eq(50)
    expect(hash.keys).to eq(user.attributes.keys - User::SERIALIZATION_EXCLUDED_ATTRIBUTES)
    expect(user.reload.wallet).to eq(999)
  end

  it "serializes the cc_balance a batch caller passes instead of summing again" do
    CcMoney.create!(user: user, cc: 70)
    expect(user.serializable_hash({ cc_balance: 12 })["wallet"]).to eq(12)
  end

  it "serializes 0 for a user with no cc_moneys and for a guest" do
    expect(user.serializable_hash["wallet"]).to eq(0)
    expect(User.new.serializable_hash["wallet"]).to eq(0)
  end

  it "does not sum when wallet is not serialized" do
    expect(user.serializable_hash(only: %w[id username]).keys).to eq(%w[id username])
  end

  it ".cc_balances sums many users in one go, 0 for a user without rows" do
    other = create(:user, :regular_user)
    none = create(:user, :regular_user)
    CcMoney.create!(user: user, cc: 30)
    CcMoney.create!(user: user, cc: -5)
    CcMoney.create!(user: other, cc: 8)
    balances = User.cc_balances([user.id, other.id, none.id])
    expect([balances[user.id], balances[other.id], balances[none.id]]).to eq([25, 8, 0])
  end
end
