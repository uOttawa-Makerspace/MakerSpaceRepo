# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/mutation_check/session")

# Reading mutant's session file.
RSpec.describe MutationCheck::Session do
  def result(killed:, type: "evil", timeout: nil, exitstatus: 0, exception: nil)
    {
      "criteria_result" => { "process_abort" => false, "test_result" => killed, "timeout" => !timeout.nil? },
      "mutation_result" => {
        "mutation_type" => type, "mutation_diff" => "-a\n+b\n",
        "isolation_result" => { "timeout" => timeout, "exception" => exception,
                                "process_status" => { "exitstatus" => exitstatus } }
      }
    }
  end

  def read(results, mutants: results.size)
    Tempfile.create("session") do |file|
      File.binwrite(file.path, Zlib.gzip(JSON.generate("subject_results" => [
        { "expression_syntax" => "Cart#total", "amount_mutations" => mutants, "coverage_results" => results,
          "tests" => %w[one two] }
      ])))
      described_class.load(file.path).methods.first
    end
  end

  it "counts the changes the specs did not catch and keeps their diffs" do
    method = read([ result(killed: true), result(killed: false) ])

    expect(method.to_h).to include(subject: "Cart#total", run: 2, tests: 2, diffs: [ "-a\n+b\n" ], crashes: 0,
      failed_unchanged: false)
    expect(method.alive).to eq(1)
    expect(method).to be_finished
  end

  it "is not finished while some of the mutants have not run" do
    expect(read([ result(killed: true) ], mutants: 2)).not_to be_finished
  end

  it "does not count the unchanged code as a survivor, and says when the specs fail on it" do
    method = read([ result(killed: false, type: "noop") ])

    expect(method.alive).to eq(0)
    expect(method.failed_unchanged).to be(true)
  end

  it "counts a kill fork that raised or exited nonzero as a crash, not one stopped for running too long" do
    method = read([ result(killed: false, exitstatus: 1), result(killed: false, exitstatus: nil),
      result(killed: false, exception: "x"), result(killed: false, timeout: 20.0, exitstatus: nil) ])

    expect(method.crashes).to eq(3)
  end

  it "is not finished when a mutant other than the changes ran out of time: its specs are slower than the limit" do
    method = read([ result(killed: false, type: "noop", timeout: 20.0), result(killed: false, timeout: 20.0) ])

    expect(method.slow).to be(true)
    expect(method).not_to be_finished
    expect(method.failed_unchanged).to be(false)
  end

  it "is finished when only changes ran out of time" do
    method = read([ result(killed: true, type: "noop"), result(killed: false, timeout: 20.0) ])

    expect(method.slow).to be(false)
    expect(method).to be_finished
  end

  it "names the time mutant gives a mutant" do
    configured = YAML.load_file(Rails.root.join("config/mutant.yml")).dig("mutation", "timeout")

    expect(described_class::TIMEOUT).to eq(configured)
  end

  it "does not take a mutant without a process status for a crash" do
    missing = result(killed: false)
    missing["mutation_result"]["isolation_result"]["process_status"] = nil

    expect(read([ missing ]).crashes).to eq(0)
  end
end
