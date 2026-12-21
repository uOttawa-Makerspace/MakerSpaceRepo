# frozen_string_literal: true

require "rails_helper"

RSpec.describe CertificationsHelper, type: :helper do
  describe "#certification_status" do
    it "shows each level with its icon and colour, as stored" do
      expect(helper.certification_status("Beginner"))
        .to eq('<span style="color: green; white-space: nowrap">🦆 Beginner</span>')
      expect(helper.certification_status("Intermediate"))
        .to eq('<span style="color: #969600; white-space: nowrap">🦩 Intermediate</span>')
      expect(helper.certification_status("Advanced"))
        .to eq('<span style="color: red; white-space: nowrap">🦅 Advanced</span>')
    end

    it "shows no level as Newbie and an unknown level as stored, both in black" do
      expect(helper.certification_status(nil))
        .to eq('<span style="color: black; white-space: nowrap">🐥 Newbie</span>')
      expect(helper.certification_status(""))
        .to eq('<span style="color: black; white-space: nowrap">🐥 Newbie</span>')
      expect(helper.certification_status("Expert"))
        .to eq('<span style="color: black; white-space: nowrap">🐥 Expert</span>')
    end
  end
end
