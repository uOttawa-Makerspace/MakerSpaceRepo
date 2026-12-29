# frozen_string_literal: true

require "rails_helper"

# How much of its day an event of the admin calendar's week view has, and where a time can be chosen beside it.
RSpec.describe "The room of an event on the admin calendar", type: :system, skip_bullet: true do
  include_context "with the new look of the admin calendar"

  before { shift("Morning shift", 9, hours: 2) }

  def share_of_the_day
    event, day = [drawn_event("Morning shift"), tuesday].map { |element| box(element) }
    (event[3] - event[2]) / (day[3] - day[2])
  end

  it "gives an event nearly the whole day in the new look, and a strip to choose a time beside it", js: true do
    open_calendar
    expect(share_of_the_day).to be > 0.85

    top, _, left, = box(drawn_event("Morning shift"))
    drag([left - 6, top + 10], [0, 60])

    expect(page).to have_css("#eventModal.show")
    expect(find("#start_time_field").value).to eq("2027-03-16T09:00")
  end

  it "keeps a quarter of the day free beside the events with the new look off", js: true do
    NewLook.new(:calendar).choose(admin, false)
    open_calendar

    expect(share_of_the_day).to be_within(0.03).of(0.75)
  end
end
