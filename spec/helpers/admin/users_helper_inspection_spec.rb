# frozen_string_literal: true

require "rails_helper"

# The small display helpers of the admin user inspection.
RSpec.describe Admin::UsersHelper, type: :helper do
  describe "#admin_time" do
    let(:time) { Time.zone.local(2026, 3, 10, 9, 5, 7) }

    it "shows a date in the admin format, or with seconds when asked" do
      expect(helper.admin_time(time)).to eq("March 10, 2026")
      expect(helper.admin_time(time, format: :admin_date_seconds)).to eq("March 10, 2026 09:05:07")
    end

    it "shows a dash for no time" do
      expect(helper.admin_time(nil)).to eq("—")
    end
  end

  describe "#admin_sentence_or_none" do
    it "joins the names as a sentence, or says none" do
      expect(helper.admin_sentence_or_none(%w[A B C])).to eq("A, B, and C")
      expect(helper.admin_sentence_or_none([])).to eq("None")
    end
  end

  describe "#admin_role_label" do
    it "names the stored role, and none for a blank one" do
      expect(helper.admin_role_label(build(:user, role: "staff"))).to eq("Staff")
      expect(helper.admin_role_label(build(:user, role: ""))).to eq("None")
    end

    it "names the stored role, not one an admin is previewing" do
      admin = build(:user, role: "admin").preview_as("regular_user")
      expect(helper.admin_role_label(admin)).to eq("Admin")
    end
  end
end
