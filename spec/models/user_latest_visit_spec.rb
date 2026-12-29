# frozen_string_literal: true

require "rails_helper"

# A user's latest visit is the lab session with the highest id, in any space, whatever its times say.
RSpec.describe "User latest visit", type: :model do
  let(:user) { create(:user, :regular_user) }
  let(:lab) { create(:space, name: "Lab One") }
  let(:annex) { create(:space, name: "Annex Two") }

  context "without visits" do
    it "has no latest visit and no location" do
      expect(user.latest_lab_session).to be_nil
      expect(user.location).to eq("no sign in yet")
    end
  end

  context "when the newest record has the earliest times" do
    let!(:older) { create(:lab_session, user: user, space: lab, sign_in_time: 1.hour.ago, sign_out_time: 1.hour.since) }
    let!(:newer) { create(:lab_session, user: user, space: annex, sign_in_time: 3.days.ago, sign_out_time: 2.days.ago) }

    it "names the highest id from the database" do
      expect(user.latest_lab_session).to eq(newer)
      expect(user.location).to eq("Annex Two")
    end

    it "names the highest id from loaded visits without another query" do
      loaded = User.includes(:lab_sessions).find(user.id)

      expect(count_queries { loaded.latest_lab_session }).to eq(0)
      expect(loaded.latest_lab_session).to eq(newer)
    end

    it "names the newest visit in one space" do
      expect(user.latest_lab_session_in(lab)).to eq(older)
    end

    it "names the newest visit in one space from loaded visits without another query" do
      loaded = User.includes(:lab_sessions).find(user.id)

      expect(count_queries { expect(loaded.latest_lab_session_in(lab)).to eq(older) }).to eq(0)
    end

    it "names the visit before the newest" do
      expect(User.includes(:lab_sessions).find(user.id).previous_lab_session).to eq(older)
    end
  end
end
