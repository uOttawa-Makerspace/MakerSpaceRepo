# frozen_string_literal: true

require "rails_helper"

# The lines of a badge's name, drawn one under the other on the badge picture.
RSpec.describe BadgesHelper, type: :helper do
  def lines(name, *limit) = helper.word_wrap_badge_name(name, *limit)

  it "keeps a name that fits on one line, single spaced" do
    expect(lines("Laser   Cutting")).to eq(["Laser Cutting"])
  end

  it "takes a line of exactly 20 characters and starts a new one for the 21st" do
    expect(lines("Intermediate Sewings")).to eq(["Intermediate Sewings"])
    expect(lines("Intermediate Sewingss")).to eq(%w[Intermediate Sewingss])
  end

  it "counts the space between words against the limit given" do
    expect(lines("abc def", 7)).to eq(["abc def"])
    expect(lines("abc def", 6)).to eq(%w[abc def])
  end

  it "fills each following line in turn" do
    expect(lines("aaa bbb ccc ddd eee", 7)).to eq(["aaa bbb", "ccc ddd", "eee"])
  end

  it "keeps a word longer than the limit whole, on its own line" do
    expect(lines("to Thermoforming at", 5)).to eq(%w[to Thermoforming at])
  end
end
