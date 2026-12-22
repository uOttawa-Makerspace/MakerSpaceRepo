# frozen_string_literal: true

require "rails_helper"

# IconCircleComponent in a browser: the spot is round, not an oval, at each size, on a phone and a desktop.
RSpec.describe "Round icon spots", type: :system do
  let(:staff) { create(:user, :staff) }

  # [width, height] of the first spot the selector finds, once it shows.
  def box(selector)
    size = page.evaluate_script("arguments[0].getBoundingClientRect().toJSON()", find(selector, match: :first))
    size.values_at("width", "height").map { |pixels| pixels.round(1) }
  end

  def spot_of_each_size
    visit emails_volunteers_path
    wait_for_built_page
    small = box(".card-header .rounded-circle")

    visit my_stats_volunteers_path
    wait_for_built_page
    medium = box(".row.g-3 .card-body > .rounded-circle")
    find("#history-tab").click
    row = box("#history-pane tbody .rounded-circle")

    { small: small, medium: medium, large: large_spot, row: row }
  end

  def large_spot
    visit volunteer_task_requests_path # nothing waits for review: the empty list's spot
    wait_for_built_page
    box("#pending-pane .text-center > .rounded-circle")
  end

  before do
    create(:volunteer_task_request, :approved, user: staff)
    log_in_as(staff)
  end

  [PhoneCheck::WIDTH, 1280].each do |width|
    it "draws every size as high as it is wide at #{width} pixels" do
      resize_to_width(width)
      boxes = spot_of_each_size

      expect(boxes.reject { |_, (wide, high)| wide == high }).to eq({})
      expect(boxes.values.map(&:first)).to all(be > 30)
    end
  end
end
