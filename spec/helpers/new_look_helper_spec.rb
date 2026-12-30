# frozen_string_literal: true

require "rails_helper"

RSpec.describe NewLookHelper, type: :helper do
  include ActiveSupport::Testing::TimeHelpers

  def day(date, locale) = I18n.with_locale(locale) { helper.new_look_day(date) }

  it "writes a day without its year, the first of a French month as an ordinal" do
    first = Date.new(2027, 3, 1)
    second = Date.new(2027, 3, 2)

    expect([day(first, :en), day(second, :en)]).to eq(["March 1", "March 2"])
    expect([day(first, :fr), day(second, :fr)]).to eq(["1er mars", "2 mars"])
  end

  it "writes the day it was in Toronto when a person chose late in the evening" do
    user = create(:user, :admin)
    look = NewLook.new(:calendar)
    travel_to(Time.find_zone!("America/Toronto").local(2027, 3, 1, 23, 30)) { look.choose(user, true) }

    since = look.roster.find { |person| person.user == user }.since

    expect(since.utc.day).to eq(2)
    expect(day(look.roster.first.since, :en)).to eq("March 1")
  end
end
