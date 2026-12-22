# frozen_string_literal: true

require "rails_helper"

# The guard behind the "a list page whose queries do not grow with its rows" shared example: it has to pass a page
# that loads its rows in one query and fail one that loads something for each row, or a green page spec means
# nothing.
RSpec.describe ListPageQueries do
  let(:rows) { [] }

  def check(per_row:, status: 200, shown: -> { rows.size })
    load_page = lambda do
      Setting.where(key: rows).to_a
      rows.each { |key| Setting.where(key: key).to_a } if per_row
      status
    end
    described_class.problems(load_page: load_page, add_rows: ->(count) { count.times { rows << "row#{rows.size}" } },
                             rows_shown: shown)
  end

  it "passes a page that reads its rows in one query" do
    expect(check(per_row: false)).to be_empty
  end

  it "fails a page that runs a query for each row, and names the statement" do
    problems = check(per_row: true)

    expect(problems.join).to include("2 queries for 2 rows").or include("queries for 2 rows")
    expect(problems.join).to include('FROM "settings"')
  end

  it "fails a page that shows no more rows with more records" do
    expect(check(per_row: false, shown: -> { 3 }).join).to include("it must show more rows to prove anything")
  end

  it "fails a page that does not answer 200" do
    expect(check(per_row: false, status: 302)).to eq(["the page answered 302, not 200"])
  end

  it "fails a page where one more of a statement and one fewer of another leave the total the same" do
    load_page = lambda do
      Setting.where(key: rows).to_a
      rows.size.times { |i| Setting.where(value: "row#{i}").to_a }
      (8 - rows.size).times { |i| User.where(id: i).to_a }
      200
    end
    problems = described_class.problems(load_page: load_page, rows_shown: -> { rows.size },
                                        add_rows: ->(count) { count.times { rows << "row#{rows.size}" } })

    expect(problems.join).to include("9 queries for 2 rows, 9 for 6").and include("2 -> 6").and include("6 -> 2")
  end

  it "does not count the length of an IN list as a different statement" do
    expect(described_class.difference(["SELECT 1 WHERE id IN ($1, $2)"], ["SELECT 1 WHERE id IN ($1, $2, $3)"]))
      .to be_empty
  end

  it "tells two long statements apart that differ only at the end" do
    columns = (0..80).map { |i| "t0.c#{i} AS t0_r#{i}" }.join(", ")
    first = "SELECT #{columns} FROM a WHERE x"
    second = "SELECT #{columns} FROM a WHERE y"
    expect(described_class.difference([first, first, second], [first, second, second]).values).to eq([[2, 1], [1, 2]])
  end

  # A store that kept entries could answer for a query on the second load and hide it (the announcement bar is
  # read through Rails.cache on every page).
  it "runs against a cache store that keeps nothing" do
    expect(Rails.cache).to be_a(ActiveSupport::Cache::NullStore)
  end

  context "as a shared example" do
    it_behaves_like "a list page whose queries do not grow with its rows" do
      let(:rows) { [] }
      let(:load_page) { -> { Setting.where(key: rows).to_a && 200 } }
      let(:add_rows) { ->(count) { count.times { rows << "row#{rows.size}" } } }
      let(:rows_shown) { -> { rows.size } }
    end
  end
end
