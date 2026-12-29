# frozen_string_literal: true

module NewLookHelper
  # A day without its year, as the lines about a new look say it: "February 28", "28 février", "1er mars".
  def new_look_day(date)
    t("new_look.day", day: date.day, ordinal: t("date.day_ordinal", number: date.day), month: l(date, format: "%B"))
  end
end
