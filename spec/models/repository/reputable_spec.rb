# frozen_string_literal: true

require "rails_helper"

RSpec.describe Repository::Reputable do
  describe "#move_members_reputation" do
    it "adds the amount to every member and takes it back with a negative amount" do
      repo = create(:repository)
      repo.users << create(:user, :regular_user)
      expect(repo.move_members_reputation(7)).to be(true)
      expect(repo.users.reload.map { it.reload.reputation }).to all(eq(7))
      repo.move_members_reputation(-7)
      expect(repo.users.reload.map { it.reload.reputation }).to all(eq(0))
    end
  end
end
