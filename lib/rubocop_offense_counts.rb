# frozen_string_literal: true

# Turns RuboCop's JSON report into the counts LintBaseline compares: offences per file and cop. A method over the
# complexity limit gets a line of its own, with its complexity as the count, so it cannot grow unnoticed. Used by
# bin/ruby-lint, which runs without Rails.
class RubocopOffenseCounts
  COMPLEXITY_COP = "Metrics/CyclomaticComplexity"
  COMPLEXITY_MESSAGE = /complexity for `(?<method>.+)` is too high\. \[(?<value>\d+)/

  def initialize(report)
    @files = report.fetch("files")
  end

  def to_h
    @files.each_with_object({}) do |file, counts|
      complex, others = file["offenses"].partition { |offense| offense["cop_name"] == COMPLEXITY_COP }
      counts.merge!(others.map { |offense| "#{file['path']}\t#{offense['cop_name']}" }.tally)
      counts.merge!(complexities(file["path"], complex))
    end
  end

  private

  # Methods of one name in a file are listed from the most complex down: "up", "up (2)".
  def complexities(path, offenses)
    by_name = offenses.map { |offense| method_and_complexity(offense["message"]) }.group_by(&:first)
    by_name.each_with_object({}) do |(name, same), counts|
      same.map(&:last).sort.reverse.each.with_index(1) do |complexity, position|
        label = position == 1 ? name : "#{name} (#{position})"
        counts["#{path}\t#{COMPLEXITY_COP}\t#{label}"] = complexity
      end
    end
  end

  def method_and_complexity(message)
    match = COMPLEXITY_MESSAGE.match(message) || raise(ArgumentError, "unknown #{COMPLEXITY_COP} message: #{message}")
    [match[:method], match[:value].to_i]
  end
end
