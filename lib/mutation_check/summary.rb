# frozen_string_literal: true

require_relative "session"

module MutationCheck
  # The report of bin/mutant-changed in Markdown, for the job summary and the terminal.
  class Summary
    DIFFS_PER_METHOD = 10
    ADVICE = "Write a spec that fails on each change below, or remove the code if it does nothing " \
             "(\"Mutation testing\" in doc/maintenance.md says what to do with an equivalent mutant). " \
             "`--update` never adds or raises a line."
    SLOW_REMEDY = "Tag the example groups that check such a method with `mutant_expression:`, so that a mutant of it " \
                  "runs only those (\"Mutation testing\" in doc/maintenance.md)."

    def initialize(verdict:, baseline:, unmutable: [], limit_minutes: nil)
      @verdict = verdict
      @baseline = baseline
      @unmutable = unmutable
      @limit_minutes = limit_minutes
    end

    def to_s
      parts = [ "## Mutation testing of changed methods", problems, headline, checked, survivors, *left_out ]
      "#{parts.compact.join("\n\n")}\n"
    end

    private

    def left_out
      [ slow,
        list("Not checked: the #{@limit_minutes} minute limit was reached", quoted(@verdict.not_checked)),
        list("Not selected by mutant", quoted(@verdict.not_selected)),
        list("Cannot be mutated (defined in a block or outside a class)", located(@unmutable)) ]
    end

    def problems
      "**This run is not valid.** #{@verdict.problems.join(' ')}" if @verdict.problems.any?
    end

    def slow
      title = "Not checked: its specs take longer than the #{Session::TIMEOUT.to_i} seconds a mutant gets"
      found = list(title, quoted(@verdict.slow))
      "#{found}\n\n#{SLOW_REMEDY}" if found
    end

    # Says nothing about survivors unless a method finished.
    def headline
      return ("No method was checked." if @verdict.problems.empty?) if @verdict.finished.empty?
      return "No new survivors#{lower}." if @baseline.over.empty?

      "#{@baseline.over.size} of #{@verdict.finished.size} checked methods have more survivors than " \
        "config/mutant-baseline.txt allows#{lower}."
    end

    def lower
      return "" unless @baseline.fewer.positive?

      ", #{@baseline.fewer} fewer than the baseline#{advice_to_update}"
    end

    def advice_to_update
      ": run bin/mutant-changed <base ref> --update" if @baseline.over.empty?
    end

    def checked
      return if @verdict.finished.empty?

      rows = @verdict.finished.map { |method| row(method) }
      head = [ "| Method | Survivors | Baseline | Mutants | Specs run |", "|---|---:|---:|---:|---:|" ]
      table = [ *head, *rows ].join("\n")
      [ table, unreached ].compact.join("\n\n")
    end

    def unreached
      return if @verdict.finished.none? { |method| method.tests.zero? }

      "A method with 0 specs run is reached by no example group: describe its class, or tag a request spec with " \
        "`mutant_expression:` (\"Mutation testing\" in doc/maintenance.md)."
    end

    def row(method)
      cells = [ "`#{method.subject}`", method.alive, @baseline.allowed(method.subject), method.mutants, method.tests ]
      "| #{cells.join(' | ')} |"
    end

    def survivors
      return if @baseline.over.empty?

      methods = @baseline.over.map { |subject, allowed, count| method_survivors(subject, allowed, count) }
      [ ADVICE, *methods ].join("\n\n")
    end

    def method_survivors(subject, allowed, count)
      diffs = @verdict.finished.find { |method| method.subject == subject }.diffs
      blocks = diffs.first(DIFFS_PER_METHOD).map { |diff| "```diff\n#{diff}```" }
      title = "### `#{subject}`: #{count} survivors, baseline #{allowed}"
      [ title, *blocks, more(subject, diffs.size) ].compact.join("\n\n")
    end

    def more(subject, total)
      return if total <= DIFFS_PER_METHOD

      "#{total - DIFFS_PER_METHOD} more: `bundle exec mutant session subject '#{subject}'` after a local run."
    end

    def quoted(subjects)
      subjects.map { |subject| "`#{subject}`" }
    end

    def located(definitions)
      definitions.map { |definition| "`#{definition.subject}` in #{definition.path}" }
    end

    def list(title, items)
      "### #{title}\n\n#{items.map { |item| "- #{item}" }.join("\n")}" if items.any?
    end
  end
end
