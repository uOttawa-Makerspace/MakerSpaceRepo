# frozen_string_literal: true

require "rails_helper"

RSpec.describe "badges/_badge_icon", type: :view do
  def numeral(level)
    render partial: "badges/badge_icon", locals: { width: 100, height: 100, level: level, name: "Laser", skill: 1 }
    Nokogiri::HTML(rendered).css("tspan[font-size]").map(&:text)
  end

  it "marks each level with its roman numeral" do
    expect(numeral("Beginner")).to eq(["I"])
    expect(numeral("Intermediate")).to eq(["II"])
    expect(numeral("Advanced")).to eq(["III"])
  end

  it "marks a badge with no level shown (\"none\") with no numeral" do
    expect(numeral("none")).to eq([])
  end

  # A certification stored without a level, or with a level outside the three, shows the top numeral.
  it "marks a missing or unknown level with the top numeral" do
    expect(numeral(nil)).to eq(["III"])
    expect(numeral("General")).to eq(["III"])
  end
end
