# frozen_string_literal: true

require "rails_helper"

# One agreement of the walk-in safety sheet: a check box and the text it agrees to.
RSpec.describe WalkInSafetySheetsHelper, type: :helper do
  def agreement(sheet)
    html = nil
    helper.fields_for(:walk_in_safety_sheet, sheet) do |f|
      html = helper.agree_check_box(:one, f) { "I have read the rules" }
      ""
    end
    Nokogiri::HTML.fragment(html)
  end

  context "on a sheet not signed yet" do
    let(:page) { agreement(WalkInSafetySheet.new) }
    let(:box) { page.at_css("input[type=checkbox]") }

    it "asks for a required, empty check box sent with the other agreements" do
      expect(box["name"]).to eq("agreement[]")
      expect(box.attributes.keys).to include("required")
      expect(box.attributes.keys).not_to include("checked", "disabled")
      expect(page.css("input[type=hidden]")).to be_empty
    end

    it "labels the box with the agreement's text" do
      expect(page.css("label").map(&:text)).to eq(["I have read the rules"])
      expect(page.at_css("label")["for"]).to eq(box["id"])
    end

    it "lays them out as one check box row" do
      expect(box.classes).to include("form-check-input")
      expect(page.at_css("label").classes).to include("form-check-label")
      expect(page.css("div.form-check > *").map(&:name)).to contain_exactly("label", "input")
    end
  end

  it "shows the box of a signed sheet ticked and not changeable" do
    box = agreement(create(:walk_in_safety_sheet, :is_adult)).at_css("input[type=checkbox]")

    expect(box.attributes.keys).to include("checked", "disabled")
  end
end
