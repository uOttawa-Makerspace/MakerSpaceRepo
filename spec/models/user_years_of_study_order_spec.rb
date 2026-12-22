# frozen_string_literal: true

require "rails_helper"

RSpec.describe User, ".years_of_study_in_order", mutant_expression: ["User.years_of_study_in_order",
                                                                       "User.year_of_study_key",
                                                                       "User.year_of_study_rank"] do
  it "keeps each year its own count and orders numbered years, Alumni, N/A, other text, then blank" do
    counts = { "N/A" => 4, nil => 1, "" => 2, "Alumni" => 3, "10" => 5, "2" => 6, "Other" => 7, "1" => 8 }
    expect(described_class.years_of_study_in_order(counts)).to eq(
      [[1, 8], [2, 6], [10, 5], ["Alumni", 3], ["N/A", 4], ["Other", 7], ["Unknown", 3]]
    )
  end

  it "takes numbered years given as numbers" do
    expect(described_class.years_of_study_in_order({ 3 => 1, "Alumni" => 2, 1 => 4 }))
      .to eq([[1, 4], [3, 1], ["Alumni", 2]])
  end

  it "counts a stored Unknown with the users who have no year" do
    expect(described_class.years_of_study_in_order({ "Unknown" => 2, nil => 1, "1" => 1 }))
      .to eq([[1, 1], ["Unknown", 3]])
  end

  it "puts Alumni and N/A ahead of other text in alphabetical order, and Unknown after it" do
    counts = { "Visiting" => 1, "N/A" => 2, nil => 3, "Abroad" => 4, "Alumni" => 5 }
    expect(described_class.years_of_study_in_order(counts))
      .to eq([["Alumni", 5], ["N/A", 2], ["Abroad", 4], ["Visiting", 1], ["Unknown", 3]])
  end

  it "puts Alumni ahead of N/A whichever was counted first" do
    [%w[Alumni N/A], %w[N/A Alumni]].each do |years|
      expect(described_class.years_of_study_in_order(years.index_with(1))).to eq([["Alumni", 1], ["N/A", 1]])
    end
  end

  it "reads a year written with spaces around it or with leading zeros as that year" do
    expect(described_class.years_of_study_in_order({ " 8 " => 1, "08" => 2, 8 => 4 })).to eq([[8, 7]])
  end

  it "gives nothing for no counts" do
    expect(described_class.years_of_study_in_order({})).to eq([])
  end
end
