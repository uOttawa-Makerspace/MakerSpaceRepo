# frozen_string_literal: true

require "rails_helper"

RSpec.describe QueryCounter do
  # Each run uses SQL text no earlier run used, so a statement cached by one run cannot change the next.
  def run_queries
    @runs = @runs.to_i + 1
    User.connection.select_value("SELECT #{@runs} AS first_probe")
    ActiveRecord::Base.transaction { User.connection.select_value("SELECT #{@runs} AS second_probe") }
    User.connection.cache do
      2.times { User.connection.select_all("SELECT #{@runs} AS third_probe") }
    end
  end

  it "returns the SQL text of each statement, leaving out transaction bookkeeping and cached hits" do
    statements = capture_queries { run_queries }
    probes = statements.grep(/_probe/)

    expect(probes.size).to eq(3)
    expect(statements.grep(/\A(BEGIN|COMMIT|SAVEPOINT|RELEASE)/i)).to be_empty
    expect(probes.grep(/third_probe/).size).to eq(1)
  end

  it "keeps cached hits when asked to" do
    expect(capture_queries(cached: true) { run_queries }.grep(/third_probe/).size).to eq(2)
  end

  it "keeps the statements whose names are not in the ignore list" do
    kept = capture_queries(ignore: []) { run_queries }
    default = capture_queries { run_queries }

    expect(kept.grep(/SAVEPOINT/)).not_to be_empty
    expect(default.grep(/SAVEPOINT/)).to be_empty
    expect(capture_queries(ignore: %w[SCHEMA]) { run_queries }.grep(/SAVEPOINT/)).not_to be_empty
  end

  it "counts what it captures with the same options" do
    expect(count_queries { run_queries }).to eq(capture_queries { run_queries }.size)
    expect(count_queries(cached: true) { run_queries }).to eq(capture_queries(cached: true) { run_queries }.size)
    expect(count_queries(ignore: []) { run_queries }).to eq(capture_queries(ignore: []) { run_queries }.size)
  end
end
