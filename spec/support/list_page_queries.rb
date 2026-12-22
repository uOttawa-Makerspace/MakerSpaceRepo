# frozen_string_literal: true

require_relative "query_counter"

# A list page runs the same number of queries whatever the number of rows it shows: a page that loads something per
# row (an association, a count, an avatar) gets slower with every row and, on a big list, slow for everyone.
# ListPageQueries renders the page with a few rows and again with more, each time after a warm-up request, and
# reports every statement that did not run the same number of times for both. Statements are compared one by one,
# not by their total, so one more of a kind and one fewer of another do not cancel out.
#
# The caller supplies:
#   load_page:  a callable that requests the page once and returns its status (`-> { get(some_path) }`);
#   add_rows:   a callable taking a number: adds that many rows to the page. Give each row its own associated
#               records (its own user, its own category) or a per-row load would look constant;
#   rows_shown: a callable counting the rows the last response shows, so the check cannot pass on a page that shows
#               none, or only the same few rows both times.
# Statements are counted as count_queries counts them: schema lookups, transaction bookkeeping and query-cache hits
# are left out.
module ListPageQueries
  extend QueryCounter

  FEW = 2
  MORE = 6

  module_function

  def problems(load_page:, add_rows:, rows_shown:, few: FEW, more: MORE)
    add_rows.call(few)
    status = load_page.call
    return ["the page answered #{status}, not 200"] unless status == 200

    small = capture_queries { load_page.call }
    shown_small = rows_shown.call
    add_rows.call(more - few)
    load_page.call
    large = capture_queries { load_page.call }
    shown_large = rows_shown.call

    [few_rows_problem(shown_small, shown_large),
     growth_problem(small, large, shown_small, shown_large)].compact
  end

  def few_rows_problem(shown_small, shown_large)
    return if shown_large > shown_small

    "the page shows #{shown_large} rows after #{shown_small}: it must show more rows to prove anything"
  end

  def growth_problem(small, large, shown_small, shown_large)
    changed = difference(small, large)
    return if changed.empty?

    "#{small.size} queries for #{shown_small} rows, #{large.size} for #{shown_large}. " \
      "Statements that ran a different number of times:\n" +
      changed.map { |sql, (before, after)| "  #{before} -> #{after}: #{sql.truncate(400)}" }.join("\n")
  end

  # Statement text without its values => [times in the short page, times in the long one], where they differ.
  def difference(small, large)
    before = small.map { |sql| shape(sql) }.tally
    after = large.map { |sql| shape(sql) }.tally
    (before.keys | after.keys).index_with { |sql| [before.fetch(sql, 0), after.fetch(sql, 0)] }
                              .reject { |_, (a, b)| a == b }
  end

  # The values gone, and a list of them written once whatever its length.
  def shape(sql)
    sql.gsub(/'[^']*'/, "?").gsub(/\b\d+\b/, "?").squish
       .gsub(/\(\$?\?(?:, \$?\?)*\)/, "(?)")
  end
end

# it_behaves_like "a list page whose queries do not grow with its rows" do
#   let(:load_page) { -> { get(things_path) } }
#   let(:add_rows) { ->(count) { count.times { create(:thing, owner: create(:user)) } } }
#   let(:rows_shown) { -> { Nokogiri::HTML(response.body).css("table tbody tr").size } }
# end
RSpec.shared_examples "a list page whose queries do not grow with its rows" do
  it "runs the same queries for a few rows and for many" do
    problems = ListPageQueries.problems(load_page: load_page, add_rows: add_rows, rows_shown: rows_shown)

    expect(problems).to be_empty, problems.join("\n")
  end
end
