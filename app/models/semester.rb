# frozen_string_literal: true

# A term of the academic year: winter, summer or fall of one year. The term a
# moment falls in is read on the calendar day of the application time zone
# (Toronto). The terms and their months are TERMS, the one place a term
# boundary is set.
class Semester
  # Each term with the months it covers, in calendar order. Together they cover the whole year.
  TERMS = { "winter" => 1..4, "summer" => 5..8, "fall" => 9..12 }.freeze

  attr_reader :term, :year

  def self.current
    containing(Date.current)
  end

  def self.containing(date)
    term, = TERMS.find { |_term, months| months.cover?(date.month) }
    new(term, date.year)
  end

  def initialize(term, year)
    @term = term
    @year = year
    @months = TERMS.fetch(term)
  end

  def first_day
    Date.new(year, @months.first, 1)
  end

  def last_day
    Date.new(year, @months.last, -1)
  end

  # The end of the last day in the application time zone. Locker rentals and faculty memberships end then.
  def end_of_term
    last_day.in_time_zone.end_of_day
  end
end
