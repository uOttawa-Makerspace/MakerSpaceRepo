# frozen_string_literal: true

require "rails_helper"

# The staff dashboard tables show each user's previous visit, so the rosters come with every user's
# visits already loaded: reading them afterwards runs no further query.
RSpec.describe "Space visit history",
  type: :model,
  mutant_expression: %w[Space#signed_in_users_with_history Space#with_visit_history
                        Space#recently_signed_out_users] do
  let(:space) { create(:space) }
  let(:inside) { create(:user, :regular_user) }
  let(:also_inside) { create(:user, :regular_user) }
  let(:elsewhere) { create(:space) }
  let(:left) { create(:user, :regular_user) }

  before do
    [inside, also_inside].each do |user|
      create(:lab_session, user: user, space: space, sign_in_time: 1.hour.ago, sign_out_time: 2.hours.from_now)
    end
    create(:lab_session, user: inside, space: elsewhere, sign_in_time: 1.day.ago, sign_out_time: 23.hours.ago)
    create(:lab_session, user: left, space: space, sign_in_time: 3.hours.ago, sign_out_time: 1.hour.ago)
  end

  def reading_visits_queries(users)
    count_queries { users.each { |user| user.lab_sessions.map(&:space_id) } }
  end

  describe "#signed_in_users_with_history" do
    it "lists the signed-in users of the space with their visits loaded" do
      users = space.signed_in_users_with_history

      expect(users).to match_array([inside, also_inside])
      expect(users.map(&:id)).to eq(space.signed_in_users.map(&:id))
      expect(reading_visits_queries(users)).to eq(0)
      expect(users.find { |user| user == inside }.lab_sessions.map(&:space_id)).to contain_exactly(space.id, elsewhere.id)
    end
  end

  describe "#recently_signed_out_users" do
    it "lists the users who left the space with their visits and memberships loaded" do
      create(:membership, user: left)

      users = space.recently_signed_out_users

      expect(users).to eq([left])
      expect(reading_visits_queries(users)).to eq(0)
      expect(count_queries { users.each { |user| user.active_membership.membership_tier.title_en } }).to eq(0)
    end
  end
end
