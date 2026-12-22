# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/rubocop_offense_counts")

# What bin/ruby-lint counts in RuboCop's report.
RSpec.describe RubocopOffenseCounts do
  def counts(*offenses)
    offenses = offenses.map { |cop, message| { "cop_name" => cop, "message" => message || "x" } }
    described_class.new("files" => [{ "path" => "app/a.rb", "offenses" => offenses }]).to_h
  end

  def complex(method, value)
    ["Metrics/CyclomaticComplexity", "Cyclomatic complexity for `#{method}` is too high. [#{value}/7]"]
  end

  it "counts the offences of a file per cop" do
    expect(counts(["Layout/LineLength"], ["Layout/LineLength"], ["Style/Semicolon"]))
      .to eq("app/a.rb\tLayout/LineLength" => 2, "app/a.rb\tStyle/Semicolon" => 1)
  end

  it "lists a method over the complexity limit by name, with its complexity" do
    expect(counts(complex("save!", 9), complex("run", 8)))
      .to eq("app/a.rb\tMetrics/CyclomaticComplexity\tsave!" => 9, "app/a.rb\tMetrics/CyclomaticComplexity\trun" => 8)
  end

  it "keeps two methods of one name apart, so one cannot grow while the other shrinks" do
    expect(counts(complex("up", 8), complex("up", 12)).values).to eq([12, 8])
    expect(counts(complex("up", 10), complex("up", 10)).values).to eq([10, 10])
  end

  it "fails on a complexity message it cannot read, instead of losing the method's complexity" do
    expect { counts(["Metrics/CyclomaticComplexity", "Too complex."]) }.to raise_error(ArgumentError, /Too complex/)
  end
end
