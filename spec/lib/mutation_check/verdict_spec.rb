# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/mutation_check/verdict")
require Rails.root.join("lib/mutation_check/session")

# Which runs can be believed.
RSpec.describe MutationCheck::Verdict do
  def method_result(subject, run: 2, crashes: 0, failed_unchanged: false)
    MutationCheck::Session::Method.new(subject: subject, mutants: 2, run: run, tests: 1, diffs: [], crashes: crashes,
      failed_unchanged: failed_unchanged)
  end

  # As mutant records it when the specs take longer on the unchanged code than a mutant gets.
  def slow_result(subject)
    unchanged = {
      "criteria_result" => { "timeout" => true },
      "mutation_result" => { "mutation_type" => "noop", "mutation_diff" => nil,
                             "isolation_result" => { "timeout" => 20.0, "exception" => nil, "process_status" => nil } }
    }
    data = { "expression_syntax" => subject, "amount_mutations" => 1, "coverage_results" => [ unchanged ],
             "tests" => %w[one] }
    MutationCheck::Session.new("subject_results" => [ data ]).methods.first
  end

  def verdict(methods, expected: %w[A#a A#b], stopped: false, subjects: methods.size)
    described_class.new(expected: expected, methods: methods, stopped: stopped, subjects: subjects)
  end

  it "believes a run that finished every method it selected, and names those it passed over" do
    result = verdict([ method_result("A#a") ])

    expect(result.problems).to be_empty
    expect(result.not_selected).to eq([ "A#b" ])
    expect(result.not_checked).to be_empty
  end

  it "refuses a run in which mutant selected nothing" do
    expect(verdict([]).problems).to eq([ "mutant selected none of the changed methods." ])
  end

  it "refuses a run that did not finish by itself" do
    unfinished = "mutant did not finish (see its output in the job log)."

    expect(verdict([ method_result("A#a") ], subjects: nil).problems).to eq([ unfinished ])
    expect(verdict([ method_result("A#a") ], subjects: 2).problems).to eq([ unfinished ])
    expect(verdict([ method_result("A#a", run: 1) ]).problems).to eq([ unfinished ])
  end

  it "lists what the time limit left out, without refusing the run" do
    result = verdict([ method_result("A#a"), method_result("A#b", run: 1) ], stopped: true, subjects: nil)

    expect(result.finished.map(&:subject)).to eq([ "A#a" ])
    expect(result.not_checked).to eq([ "A#b" ])
    expect(result.not_selected).to be_empty
    expect(result.problems).to be_empty
  end

  it "refuses crashed mutants and specs that fail on the unchanged code, also in a stopped run" do
    result = verdict([ method_result("A#a", crashes: 2, failed_unchanged: true) ], stopped: true)

    expect(result.problems).to eq([ "Mutants crashed their process, which mutant counts as surviving: A#a (2).",
      "The specs do not pass on the unchanged code of A#a." ])
  end

  it "leaves out a method whose specs are too slow, finished run or stopped one, without refusing the run" do
    [ false, true ].each do |stopped|
      result = verdict([ method_result("A#a"), slow_result("A#b") ], stopped: stopped)

      expect(result.finished.map(&:subject)).to eq([ "A#a" ])
      expect(result.slow).to eq([ "A#b" ])
      expect(result.survivor_counts).to eq({ "A#a" => 0 })
      expect(result.not_checked).to be_empty
      expect(result.problems).to be_empty
    end
  end

  it "does not refuse a run in which every method is too slow" do
    result = verdict([ slow_result("A#a"), slow_result("A#b") ], stopped: true)

    expect(result.finished).to be_empty
    expect(result.problems).to be_empty
  end

  it "refuses a run stopped at the time limit before any method finished" do
    message = "The time limit was reached before any method finished."

    expect(verdict([], stopped: true, subjects: nil).problems).to eq([ message ])
    expect(verdict([ method_result("A#a", run: 1) ], stopped: true, subjects: nil).problems).to eq([ message ])
  end

  it "names every method that crashed or fails on the unchanged code" do
    methods = %w[A#a A#b].map { |name| method_result(name, crashes: 1, failed_unchanged: true) }

    expect(verdict(methods).problems).to eq([
      "Mutants crashed their process, which mutant counts as surviving: A#a (1), A#b (1).",
      "The specs do not pass on the unchanged code of A#a, A#b." ])
  end

  it "does not call a method the time limit kept mutant from reaching one it passed over" do
    result = verdict([ method_result("A#a") ], stopped: true, subjects: nil)

    expect(result.not_selected).to be_empty
    expect(result.not_checked).to eq([ "A#b" ])
  end
end
