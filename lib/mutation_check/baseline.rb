# frozen_string_literal: true

require_relative "../lint_baseline"

module MutationCheck
  # The mutants known to survive, one "count<TAB>subject" line per method (config/mutant-baseline.txt): the lint
  # baseline's file and rule, so a method's count may fall but never rise, and a method without a line may have
  # none. `current` holds only the methods that just ran, so the other lines are neither judged nor rewritten.
  class Baseline < LintBaseline
    def initialize(path:, current:)
      super(name: "mutant-changed", path: path, current: current)
    end

    # [subject, baseline count, survivors now] of each method over its line.
    def over
      added.map { |subject, count| [ subject, allowed(subject), count ] }
    end

    def allowed(subject)
      known[subject]
    end

    # How many survivors the methods that ran have fewer than their lines.
    def fewer
      @current.sum { |subject, count| [ allowed(subject) - count, 0 ].max }
    end

    # Rewrites the lines of the methods that ran; a method left without survivors loses its line. A method over its
    # line keeps it as it is, without one if it had none, so new survivors are never recorded this way. A first
    # record of a method looks the same as new survivors, so it is written by hand.
    def rewrite
      lines = known.merge(@current.except(*added.map(&:first))).select { |_, count| count.positive? }
      File.write(@path, lines.sort.map { |subject, count| "#{count}\t#{subject}\n" }.join)
    end
  end
end
