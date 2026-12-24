# frozen_string_literal: true

require "rails_helper"
names = %w[baseline changed_methods session verdict summary]
names.each { |name| require Rails.root.join("lib/mutation_check/#{name}") }

# The Markdown the job summary shows.
RSpec.describe MutationCheck::Summary do
  let(:file) { Tempfile.new("mutant-baseline") }

  before { File.write(file.path, "2\tCart#total\n") }
  after { file.close! }

  def method_result(subject, survivors:, run: 20)
    MutationCheck::Session::Method.new(subject: subject, mutants: 20, run: run, tests: 3,
      diffs: (1..survivors).map { |number| "-old\n+new #{number}\n" }, crashes: 0, failed_unchanged: false)
  end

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

  def summary(methods, expected: methods.map(&:subject), stopped: false, unmutable: [])
    verdict = MutationCheck::Verdict.new(expected: expected, methods: methods, stopped: stopped, subjects: methods.size)
    baseline = MutationCheck::Baseline.new(path: file.path, current: verdict.survivor_counts)
    described_class.new(verdict: verdict, baseline: baseline, unmutable: unmutable, limit_minutes: 30).to_s
  end

  it "lists the methods checked when none has more survivors than its line" do
    text = summary([ method_result("Cart#total", survivors: 2) ])

    expect(text).to include("No new survivors.", "| `Cart#total` | 2 | 2 | 20 | 3 |")
    expect(text).not_to include("```diff", "not valid", "Not checked")
  end

  it "says what to do about a method that no spec reaches" do
    unreached = method_result("Cart#total", survivors: 2)
    unreached.tests = 0

    expect(summary([ unreached ])).to include("A method with 0 specs run is reached by no example group")
    expect(summary([ method_result("Cart#total", survivors: 2) ])).not_to include("0 specs run")
  end

  it "says how to lower the baseline when there are fewer" do
    expect(summary([ method_result("Cart#total", survivors: 0) ]))
      .to include("No new survivors, 2 fewer than the baseline: run bin/mutant-changed <base ref> --update.")
  end

  it "shows the surviving changes of a method over its line, at most ten, with what to do" do
    text = summary([ method_result("Cart#new", survivors: 12) ])

    expect(text).to include("1 of 1 checked methods have more survivors", "### `Cart#new`: 12 survivors, baseline 0",
      described_class::ADVICE, "+new 10", "2 more: `bundle exec mutant session subject 'Cart#new'`")
    expect(text).not_to include("+new 11")
  end

  it "lists what was not checked, not selected and cannot be mutated" do
    stopped = summary([ method_result("Cart#total", survivors: 2) ], expected: %w[Cart#total Cart#slow], stopped: true)
    in_block = MutationCheck::ChangedMethods::Definition.new(subject: "Cart.in_block", path: "app/models/cart.rb")
    finished = summary([ method_result("Cart#total", survivors: 2) ], expected: %w[Cart#total Cart#skipped],
      unmutable: [ in_block ])

    expect(stopped).to include("Not checked: the 30 minute limit was reached\n\n- `Cart#slow`")
    expect(finished).to include("Not selected by mutant\n\n- `Cart#skipped`", "- `Cart.in_block` in app/models/cart.rb")
  end

  it "says first that a run is not valid" do
    text = summary([], expected: %w[Cart#total])

    expect(text).to include("**This run is not valid.** mutant selected none of the changed methods.")
  end

  it "lists a method whose specs are too slow as not checked, with what to do" do
    text = summary([ method_result("Cart#new", survivors: 0), slow_result("Cart#total") ])

    expect(text).to include("No new survivors.",
      "### Not checked: its specs take longer than the 20 seconds a mutant gets", "- `Cart#total`",
      "`mutant_expression:`")
    expect(text).not_to include("| `Cart#total`", "--update", "not valid")
  end

  it "does not claim anything about survivors when every method is too slow" do
    text = summary([ slow_result("Cart#total") ])

    expect(text).to include("No method was checked.", "- `Cart#total`")
    expect(text).not_to include("No new survivors", "not valid")
  end

  it "says nothing about survivors when the time limit was reached before any method finished" do
    text = summary([ method_result("Cart#total", survivors: 0, run: 1) ], stopped: true)

    expect(text).to include("**This run is not valid.** The time limit was reached before any method finished.",
      "- `Cart#total`")
    expect(text).not_to include("No new survivors", "No method was checked")
  end

  it "does not advise --update while a method is over its line" do
    text = summary([ method_result("Cart#total", survivors: 0), method_result("Cart#new", survivors: 1) ])

    expect(text).to include("1 of 2 checked methods have more survivors", "2 fewer than the baseline",
      "`--update` never adds or raises a line")
    expect(text).not_to include("run bin/mutant-changed")
  end

  it "writes the whole report: verdict, table, survivors and what was left out" do
    unreached = method_result("Cart#new", survivors: 12)
    unreached.tests = 0
    methods = [ method_result("Cart#first", survivors: 0), unreached, method_result("Cart#total", survivors: 2),
      slow_result("Cart#slow") ]
    in_block = MutationCheck::ChangedMethods::Definition.new(subject: "Cart.in_block", path: "app/models/cart.rb")
    expected_subjects = methods.map(&:subject) + %w[Cart#late Cart#later]
    diffs = (1..10).map { |number| "```diff\n-old\n+new #{number}\n```" }.join("\n\n")

    text = summary(methods, expected: expected_subjects, stopped: true, unmutable: [ in_block ])

    expect(text).to eq(<<~MARKDOWN)
      ## Mutation testing of changed methods

      1 of 3 checked methods have more survivors than config/mutant-baseline.txt allows.

      | Method | Survivors | Baseline | Mutants | Specs run |
      |---|---:|---:|---:|---:|
      | `Cart#first` | 0 | 0 | 20 | 3 |
      | `Cart#new` | 12 | 0 | 20 | 0 |
      | `Cart#total` | 2 | 2 | 20 | 3 |

      A method with 0 specs run is reached by no example group: describe its class, or tag a request spec with `mutant_expression:` ("Mutation testing" in doc/maintenance.md).

      #{described_class::ADVICE}

      ### `Cart#new`: 12 survivors, baseline 0

      #{diffs}

      2 more: `bundle exec mutant session subject 'Cart#new'` after a local run.

      ### Not checked: its specs take longer than the 20 seconds a mutant gets

      - `Cart#slow`

      #{described_class::SLOW_REMEDY}

      ### Not checked: the 30 minute limit was reached

      - `Cart#late`
      - `Cart#later`

      ### Cannot be mutated (defined in a block or outside a class)

      - `Cart.in_block` in app/models/cart.rb
    MARKDOWN
  end

  it "writes nothing but the table when there is nothing to report" do
    expect(summary([ method_result("Cart#total", survivors: 2) ])).to eq(<<~MARKDOWN)
      ## Mutation testing of changed methods

      No new survivors.

      | Method | Survivors | Baseline | Mutants | Specs run |
      |---|---:|---:|---:|---:|
      | `Cart#total` | 2 | 2 | 20 | 3 |
    MARKDOWN
  end

  it "has no table when no method was checked" do
    expect(summary([ slow_result("Cart#total") ])).to eq(<<~MARKDOWN)
      ## Mutation testing of changed methods

      No method was checked.

      ### Not checked: its specs take longer than the 20 seconds a mutant gets

      - `Cart#total`

      #{described_class::SLOW_REMEDY}
    MARKDOWN
  end

  it "shows ten surviving changes or fewer without pointing at more" do
    [ 1, 10 ].each do |survivors|
      text = summary([ method_result("Cart#new", survivors: survivors) ])

      expect(text).to include("+new #{survivors}\n").and(satisfy { |shown| shown.exclude?("more:") })
    end
  end

  it "ends the report with the last surviving change when nothing was left out" do
    expect(summary([ method_result("Cart#new", survivors: 1) ])).to end_with("```diff\n-old\n+new 1\n```\n")
  end

  it "says every reason a run is not valid" do
    method = method_result("Cart#total", survivors: 2)
    method.crashes = 1
    method.failed_unchanged = true

    expect(summary([ method ])).to include("**This run is not valid.** Mutants crashed their process, which mutant " \
      "counts as surviving: Cart#total (1). The specs do not pass on the unchanged code of Cart#total.\n\n")
  end
end
