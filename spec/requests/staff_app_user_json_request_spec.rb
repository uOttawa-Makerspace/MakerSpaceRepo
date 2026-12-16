# frozen_string_literal: true

require "rails_helper"

# The user JSON the staff app receives at login, at the signed-in check and on a profile
# carries only the fields the staff app reads.
RSpec.describe "Staff app user JSON", type: :request do
  let(:password) { "asa32A353#" }
  let(:user) { create(:user, :regular_user) }

  # The token's expiry is "now + 14 days" to the second, so the expected token is built in the same frozen second.
  before { freeze_time }

  def login_json!(who)
    post login_authentication_path, params: { username_email: who.username, password: password }, as: :json
  end

  it "login sends the user's id, username and role" do
    login_json!(user)

    expect(response).to have_http_status(:ok)
    body = response.parsed_body
    expect(body["user"]).to eq("id" => user.id, "username" => user.username, "role" => user.role)
    expect(body["signed_in"]).to be(true)
    expect(body["token"]).to eq(user.reload.token)
  end

  it "the signed-in check sends the user's id, username and role" do
    login_json!(user)
    get check_signed_in_path

    body = response.parsed_body
    expect(body["user"]).to eq("id" => user.id, "username" => user.username, "role" => user.role)
    expect(body["signed_in"]).to eq("true")
    expect(body["token"]).to eq(user.reload.token)
  end

  it "the profile sends the fields the profile page shows, and the card number of a linked card" do
    Rfid.create!(card_number: "abc123", user: user)
    login_json!(user)
    get user_path(user.username), as: :json

    expect(response).to have_http_status(:ok)
    profile = response.parsed_body["user"]
    expect(profile.keys).to match_array(
      %w[id username name email faculty program year_of_study identity role rfid]
    )
    expect(profile).to include("id" => user.id, "username" => user.username, "email" => user.email)
    expect(profile["rfid"]).to eq("card_number" => "abc123")
    expect(response.parsed_body.keys).to match_array(%w[user programs certifications])
  end

  it "the profile of a user with no card has no rfid" do
    login_json!(user)
    get user_path(user.username), as: :json

    expect(response.parsed_body["user"].keys).to match_array(
      %w[id username name email faculty program year_of_study identity role]
    )
  end
end
