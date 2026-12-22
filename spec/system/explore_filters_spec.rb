# frozen_string_literal: true

require "rails_helper"

# Each filter's box stands on the first line of its own label, also when the French label is long.
RSpec.describe "Explore filters", type: :system do
  # The labels whose box is not level with the first line of the label.
  def strayed_boxes
    page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("fieldset .form-check")).filter((row) => {
        const box = row.querySelector("input").getBoundingClientRect()
        const line = row.querySelector("label").getClientRects()[0]
        const middle = box.top + box.height / 2
        return middle < line.top || middle > line.top + Math.min(line.height, 24)
      }).map((row) => row.textContent.trim())
    JS
  end

  [1280, 390].each do |width|
    it "are level with their labels at #{width} pixels" do
      resize_to_width(width)

      visit explore_path(locale: "fr")

      expect(page).to have_css("fieldset .form-check", count: 14)
      expect(strayed_boxes).to eq([])
    end
  end

  it "starts each panel's title where its boxes start" do
    visit explore_path

    expect(page).to have_css("fieldset .form-check")
    offsets = page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("fieldset.card")).map((panel) => {
        const title = panel.querySelector("legend")
        const start = title.getBoundingClientRect().left + parseFloat(getComputedStyle(title).paddingLeft)
        return Math.round(panel.querySelector(".form-check input").getBoundingClientRect().left - start)
      })
    JS
    expect(offsets).to eq([0, 0])
  end
end
