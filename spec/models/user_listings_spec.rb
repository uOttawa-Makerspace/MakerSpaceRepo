# frozen_string_literal: true

require "rails_helper"

# Which users the renter list holds, and how users are counted by identity for the report charts.
RSpec.describe User, ".eligible_renters", type: :model do
  it "lists accounts that are neither deleted nor deactivated" do
    active = create(:user, :regular_user)
    deleted = create(:user, :regular_user)
    deleted.update_columns(deleted: true)
    deactivated = create(:user, :regular_user)
    deactivated.deactivate!(by: create(:user, :admin))

    expect(described_class.eligible_renters.where(id: [active, deleted, deactivated].map(&:id)).to_a).to eq([active])
  end
end

RSpec.describe User, ".count_by_identity_chart_label", type: :model,
                                                       mutant_expression: ["User.count_by_identity_chart_label",
                                                                           "User.identity_chart_label"] do
  def account(identity)
    create(:user, :regular_user).tap { |user| user.update_columns(identity: identity) }
  end

  it "counts the users asked about by identity as the charts name it, a missing one as Unknown" do
    identities = ["community_member", "community_member", "faculty_member", "unknown", nil]
    accounts = identities.map { |identity| account(identity) }
    account("faculty_member")

    expect(described_class.where(id: accounts.map(&:id)).count_by_identity_chart_label)
      .to eq("Community member" => 2, "Faculty member" => 1, "Unknown" => 2)
  end
end
