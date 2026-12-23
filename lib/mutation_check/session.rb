# frozen_string_literal: true

require "json"
require "zlib"

module MutationCheck
  # What one mutant run recorded in .mutant/results/<id>.json.gz (mutant 0.17: result/json_writer.rb, result.rb).
  # mutant writes the file while it runs and once more when it ends, also when it is interrupted, so a method may be
  # in it with only some of its mutants run.
  class Session
    # The seconds mutant gives a mutant (config/mutant.yml, mutation: timeout). mutant counts one that runs longer
    # as caught, whatever it changed.
    TIMEOUT = 20.0

    # `slow`: a run of the unchanged code took longer than that, so no survivor count of the method means anything.
    Method = Struct.new(:subject, :mutants, :run, :tests, :diffs, :crashes, :failed_unchanged, :slow,
      keyword_init: true) do
      def complete?
        run == mutants
      end

      def finished?
        complete? && !slow
      end

      def alive
        diffs.size
      end
    end

    def self.load(path)
      new(JSON.parse(Zlib.gunzip(File.binread(path))))
    end

    def initialize(data)
      @subjects = data.fetch("subject_results")
    end

    def methods
      @subjects.map { |subject| method_result(subject) }
    end

    private

    def method_result(subject)
      results = subject.fetch("coverage_results")
      survivors, unchanged = survivors(results).partition { |result| result["mutation_type"] == "evil" }
      Method.new(subject: subject.fetch("expression_syntax"), mutants: subject.fetch("amount_mutations"),
        run: results.size, tests: subject.fetch("tests").size, crashes: crashes(results),
        diffs: survivors.map { |result| result["mutation_diff"] }, failed_unchanged: unchanged.any?,
        slow: slow?(results))
    end

    # The mutation results no criterion covers: the specs passed, or the kill fork did not finish.
    def survivors(results)
      alive = results.reject { |result| result.fetch("criteria_result").values.any? }
      alive.map { |result| result.fetch("mutation_result") }
    end

    def slow?(results)
      results.any? do |result|
        mutation = result.fetch("mutation_result")
        mutation["mutation_type"] != "evil" && !!mutation.fetch("isolation_result")["timeout"]
      end
    end

    def crashes(results)
      results.count { |result| crashed?(result.fetch("mutation_result").fetch("isolation_result")) }
    end

    # A kill fork that raised or exited nonzero, other than one stopped for running too long.
    def crashed?(isolation)
      return false if isolation["timeout"]

      status = isolation["process_status"]
      !!isolation["exception"] || (!status.nil? && status["exitstatus"] != 0)
    end
  end
end
