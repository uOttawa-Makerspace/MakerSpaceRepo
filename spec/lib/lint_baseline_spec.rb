# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/lint_baseline")

# The check behind bin/erb-lint and bin/ruby-lint: known offences pass, more of them or a new one fails.
RSpec.describe LintBaseline do
  let(:file) { Tempfile.new("lint-baseline") }
  let(:out) { StringIO.new }
  let(:err) { StringIO.new }

  before { File.write(file.path, "2\tapp/a.rb\tLayout/LineLength\n9\tapp/a.rb\tMetrics/CyclomaticComplexity\tbig\n") }
  after { file.close! }

  def run(current, *argv)
    described_class.new(name: "ruby-lint", path: file.path, current: current).run(argv, out: out, err: err)
  end

  let(:known) { { "app/a.rb\tLayout/LineLength" => 2, "app/a.rb\tMetrics/CyclomaticComplexity\tbig" => 9 } }

  it "passes on the known offences" do
    expect(run(known)).to eq(0)
    expect(out.string).to eq("ruby-lint: no new offenses (11 baselined)\n")
  end

  it "fails when a file gains an offence it already has, naming the file and both counts" do
    expect(run(known.merge("app/a.rb\tLayout/LineLength" => 3))).to eq(1)
    expect(err.string).to include("2 -> 3  app/a.rb  Layout/LineLength")
    expect(err.string).not_to include("CyclomaticComplexity")
  end

  it "fails when a method over the complexity limit grows" do
    expect(run(known.merge("app/a.rb\tMetrics/CyclomaticComplexity\tbig" => 10))).to eq(1)
    expect(err.string).to include("9 -> 10  app/a.rb  Metrics/CyclomaticComplexity  big")
  end

  it "fails on an offence in a file that had none, even when another file has fewer" do
    expect(run({ "app/new.rb\tLint/UselessAssignment" => 1 })).to eq(1)
    expect(err.string).to include("0 -> 1  app/new.rb  Lint/UselessAssignment")
  end

  it "passes with fewer offences and says how to record it" do
    expect(run({ "app/a.rb\tLayout/LineLength" => 1 })).to eq(0)
    expect(out.string).to include("10 fewer than the baseline: run bin/ruby-lint --update")
  end

  it "rewrites the baseline with --update, after which the old count fails" do
    expect(run({ "app/a.rb\tLayout/LineLength" => 1 }, "--update")).to eq(0)
    expect(File.read(file.path)).to eq("1\tapp/a.rb\tLayout/LineLength\n")
    expect(run(known)).to eq(1)
  end
end
