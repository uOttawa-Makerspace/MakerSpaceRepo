# frozen_string_literal: true

require "rails_helper"

# The staff app's user JSON (login, check_signed_in, the staff dashboard, the profile) carries a
# `wallet` key: the user's CC balance (the cc_moneys sum), an integer like the users.wallet column.
RSpec.describe "User JSON wallet",
  type: :request,
  mutant_expression: ["SessionsController*", "UsersController*", "StaffDashboardController*"] do
  let(:password) { "asa32A353#" }
  let!(:space) { create(:space) }
  let(:user) { create(:user, :regular_user) }

  before do
    create(:cc_money, user: user, cc: 40)
    create(:cc_money, user: user, cc: -15)
    user.update_columns(wallet: 999) # a stored value that no longer matches the ledger
  end

  def expect_balance(payload, balance)
    expect(payload["wallet"]).to eq(balance)
    expect(payload["wallet"]).to be_a(Integer)
    expect(payload.keys).to include("wallet")
  end

  def login_json!(who)
    post login_authentication_path, params: { username_email: who.username, password: password }, as: :json
  end

  it "login JSON sends the CC balance as wallet" do
    login_json!(user)
    expect_balance(response.parsed_body["user"], 25)
  end

  it "check_signed_in sends the CC balance as wallet" do
    login_json!(user)
    get check_signed_in_path
    expect_balance(response.parsed_body["user"], 25)
  end

  it "the profile JSON sends the CC balance as wallet" do
    login_json!(user)
    get user_path(user.username), as: :json
    expect_balance(response.parsed_body["user"], 25)
  end

  it "a user with no CC rows has a wallet of 0" do
    fresh = create(:user, :regular_user)
    login_json!(fresh)
    expect_balance(response.parsed_body["user"], 0)
  end

  it "the staff dashboard sends each signed-in user's CC balance as wallet" do
    other = create(:user, :regular_user)
    create(:cc_money, user: other, cc: 7)
    [user, other].each do |u|
      create(:lab_session, space: space, user: u, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    end
    staff = create(:user, :staff, space: space)
    login_json!(staff)

    get staff_dashboard_index_path, as: :json

    entries = response.parsed_body["space_users"].index_by { |u| u["id"] }
    expect(entries[user.id]["wallet"]).to eq(25)
    expect(entries[other.id]["wallet"]).to eq(7)
    expect(entries[other.id]["wallet"]).to be_a(Integer)
  end

  it "reading the JSON writes nothing to users.wallet" do
    login_json!(user)
    get check_signed_in_path
    expect(user.reload.wallet).to eq(999)
  end
end
