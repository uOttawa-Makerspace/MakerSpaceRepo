# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/mutation_check/baseline")

# The survivors known before a change: a method may keep or lose them, never gain.
RSpec.describe MutationCheck::Baseline do
  let(:file) { Tempfile.new("mutant-baseline") }

  before { File.write(file.path, "4\tCart#total\n2\tCart.find\n7\tOther#untouched\n") }
  after { file.close! }

  def baseline(current)
    described_class.new(path: file.path, current: current)
  end

  it "accepts as many survivors as the line says" do
    result = baseline({ "Cart#total" => 4 })

    expect(result.over).to be_empty
    expect(result.fewer).to eq(0)
  end

  it "reports a method with more survivors than its line, with both counts" do
    expect(baseline({ "Cart#total" => 5, "Cart.find" => 2 }).over).to eq([ [ "Cart#total", 4, 5 ] ])
  end

  it "allows none to a method without a line" do
    expect(baseline({ "Cart#new_method" => 1 }).over).to eq([ [ "Cart#new_method", 0, 1 ] ])
    expect(baseline({ "Cart#new_method" => 0 }).over).to be_empty
  end

  it "counts the survivors gained back only among the methods that ran" do
    expect(baseline({ "Cart#total" => 1, "Cart.find" => 3 }).fewer).to eq(3)
  end

  it "rewrites only the lines of the methods that ran, dropping those with none left" do
    baseline({ "Cart#total" => 1, "Cart.find" => 0 }).rewrite

    expect(File.read(file.path)).to eq("1\tCart#total\n7\tOther#untouched\n")
  end

  it "never raises a line or adds one for a method over its line" do
    baseline({ "Cart#total" => 5, "Cart.find" => 1, "Cart#added" => 2 }).rewrite

    expect(File.read(file.path)).to eq("4\tCart#total\n1\tCart.find\n7\tOther#untouched\n")
  end

  it "rewrites the file sorted by method, also after a line written by hand out of order" do
    File.write(file.path, "7\tOther#untouched\n4\tCart#total\n")
    baseline({ "Cart#total" => 4 }).rewrite

    expect(File.read(file.path)).to eq("4\tCart#total\n7\tOther#untouched\n")
  end
end
