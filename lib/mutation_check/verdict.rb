# frozen_string_literal: true

module MutationCheck
  # Whether a run can be believed, and which of its methods finished. `expected` are the subjects given to mutant,
  # `methods` what its session recorded (Session#methods), `stopped` whether the time limit ended it, and `subjects`
  # the number mutant reported when it finished by itself (nil when it did not report).
  class Verdict
    def initialize(expected:, methods:, stopped:, subjects: nil)
      @expected = expected
      @methods = methods
      @stopped = stopped
      @subjects = subjects
    end

    def finished
      @finished ||= @methods.select(&:finished?)
    end

    # { subject => survivors } of the methods that can be judged.
    def survivor_counts
      finished.to_h { |method| [ method.subject, method.alive ] }
    end

    # Methods whose specs take longer than a mutant gets: neither judged nor part of what the time limit left out.
    def slow
      @methods.select(&:slow).map(&:subject)
    end

    def not_checked
      @stopped ? @expected - finished.map(&:subject) - slow : []
    end

    # Methods mutant passed over although it was given their names (# mutant:disable, redefined later, ...).
    def not_selected
      @stopped ? [] : @expected - @methods.map(&:subject)
    end

    # Why the run proves nothing; empty for a run that can be believed.
    def problems
      [ crashed, unchanged, unfinished, nothing_in_time ].compact
    end

    private

    def crashed
      methods = @methods.select { |method| method.crashes.positive? }
      return if methods.empty?

      names = methods.map { |method| "#{method.subject} (#{method.crashes})" }.join(", ")
      "Mutants crashed their process, which mutant counts as surviving: #{names}."
    end

    def unchanged
      names = @methods.select(&:failed_unchanged).map(&:subject)
      "The specs do not pass on the unchanged code of #{names.join(', ')}." if names.any?
    end

    def unfinished
      return if @stopped
      return "mutant did not finish (see its output in the job log)." unless complete?

      "mutant selected none of the changed methods." if @methods.empty?
    end

    def nothing_in_time
      "The time limit was reached before any method finished." if finished.empty? && not_checked.any?
    end

    def complete?
      @subjects == @methods.size && @methods.all?(&:complete?)
    end
  end
end
