# frozen_string_literal: true

require "rails_helper"

RSpec.describe NewLookHelper, type: :helper do
  def day(date, locale) = I18n.with_locale(locale) { helper.new_look_day(date) }

  it "writes a day without its year, the first of a French month as an ordinal" do
    first = Date.new(2027, 3, 1)
    second = Date.new(2027, 3, 2)

    expect([day(first, :en), day(second, :en)]).to eq(["March 1", "March 2"])
    expect([day(first, :fr), day(second, :fr)]).to eq(["1er mars", "2 mars"])
  end
end
