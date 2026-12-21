# frozen_string_literal: true

require "rails_helper"

# Every place that names a term of the year agrees with Semester, the one source of term boundaries.
RSpec.describe "Term boundaries" do
  months = {
    1 => "winter", 2 => "winter", 3 => "winter", 4 => "winter",
    5 => "summer", 6 => "summer", 7 => "summer", 8 => "summer",
    9 => "fall", 10 => "fall", 11 => "fall", 12 => "fall"
  }

  it "Semester places every month of the year in one term" do
    expect(months.keys.index_with { |month| Semester.containing(Date.new(2026, month, 15)).term }).to eq(months)
  end

  [2025, 2024].each do |year|
    it "gives every day of #{year} the same term in Semester, DesignDay and ReportPeriod" do
      (Date.new(year, 1, 1)..Date.new(year, 12, 31)).each do |day|
        term = months.fetch(day.month)
        expect(Semester.containing(day).term).to eq(term)
        expect(DesignDay.new(day: day).semester).to eq(term.to_sym)
        period = ReportPeriod.semester(term, year)
        expect(period.first_day..period.last_day).to cover(day)
        (months.values.uniq - [term]).each do |other|
          other_period = ReportPeriod.semester(other, year)
          expect(other_period.first_day..other_period.last_day).not_to cover(day)
        end
      end
    end
  end

  it "ReportPeriod covers each term from its first to its last day, in a leap year too" do
    expect(%w[winter summer fall].map { |term| ReportPeriod.semester(term, 2024).then { |p| [p.first_day.to_s, p.last_day.to_s] } })
      .to eq([%w[2024-01-01 2024-04-30], %w[2024-05-01 2024-08-31], %w[2024-09-01 2024-12-31]])
  end

  it "names the same terms in project proposals as in Semester, with their stored numbers unchanged" do
    expect(ProjectProposal.seasons).to eq("fall" => 0, "summer" => 1, "winter" => 2)
    expect(ProjectProposal.seasons.keys).to match_array(Semester::TERMS.keys)
  end

  it "starts a report with no first day on 1 June 2015" do
    expect(ReportPeriod::RECORDS_START).to eq(Date.new(2015, 6, 1))
  end
end
