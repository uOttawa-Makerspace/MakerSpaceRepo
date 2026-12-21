# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApiAccessToken, ".user_for" do
  let(:user) { create(:user) }
  let(:token) { described_class.issue(user).first }

  def claims(**overrides)
    { user_id: user.id, ver: user.token_version, typ: described_class::TYPE, iat: Time.current.to_i, exp: 10.minutes.from_now.to_i }.merge(overrides)
  end

  def sign(payload, secret = described_class.secret)
    JWT.encode(payload, secret, "HS256")
  end

  def user_for(header)
    described_class.user_for(header)
  end

  it "returns the user of a valid Bearer token, whatever the case of the scheme" do
    expect(user_for("Bearer #{token}")).to eq(user)
    expect(user_for("bearer #{token}")).to eq(user)
  end

  it "rejects a missing or malformed header" do
    expect(user_for(nil)).to be_nil
    expect(user_for("")).to be_nil
    expect(user_for("Bearer")).to be_nil
    expect(user_for(token)).to be_nil
    expect(user_for("Basic #{token}")).to be_nil
    expect(user_for("Bearer #{token} extra")).to be_nil
  end

  it "rejects a token that does not decode, is expired or is signed with another key" do
    expect(user_for("Bearer not-a-token")).to be_nil
    expect(user_for("Bearer #{sign(claims(exp: 1.minute.ago.to_i))}")).to be_nil
    expect(user_for("Bearer #{sign(claims, 'another secret')}")).to be_nil
  end

  it "rejects a token that is not an access token" do
    expect(user_for("Bearer #{sign(claims(typ: 'refresh'))}")).to be_nil
    expect(user_for("Bearer #{sign(claims.except(:typ))}")).to be_nil
  end

  it "rejects a token for an unknown, soft-deleted or deactivated user" do
    expect(user_for("Bearer #{sign(claims(user_id: 0))}")).to be_nil
    soft_deleted = create(:user)
    soft_deleted.update_columns(deleted: true)
    expect(user_for("Bearer #{described_class.issue(soft_deleted).first}")).to be_nil
    gone = create(:user)
    header = "Bearer #{described_class.issue(gone).first}"
    User.where(id: gone.id).update_all(deactivated_at: Time.current)
    expect(user_for(header)).to be_nil
  end

  it "rejects a token whose version differs from the user's, or that has none" do
    expect(user_for("Bearer #{sign(claims(ver: user.token_version + 1))}")).to be_nil
    expect(user_for("Bearer #{sign(claims.except(:ver))}")).to be_nil
    header = "Bearer #{token}"
    user.update_columns(token_version: user.token_version + 1)
    expect(user_for(header)).to be_nil
  end
end
