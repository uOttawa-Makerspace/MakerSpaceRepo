# frozen_string_literal: true

require "rails_helper"

# The opening-hours days of the contact edit page on a 390px phone: the day's name, its state and its
# two times stay apart, and each field is large enough to read and tap.
RSpec.describe "Contact info opening hours on a phone", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }
  let(:info) { create(:contact_info, name: "Front Desk") }

  before do
    info.opening_hours.create!(target_en: "Weekdays", monday_opening: "09:00", monday_closing: "17:30")
    log_in_as(admin)
  end

  # For each day: the pairs of its parts that cover one another, and the fields too small to use.
  def day_problems
    page.evaluate_script(<<~JS)
      Array.from(document.querySelectorAll("#openingHours select[id$='_closed_all_day']")).flatMap((select) => {
        const day = select.id.replace(/.*_(\\w+?)_closed_all_day$/, "$1")
        const parts = Array.from(select.closest(".row").querySelectorAll("select, input, label"))
        const boxes = parts.map((part) => part.getBoundingClientRect())
        const problems = []
        boxes.forEach((a, i) => boxes.forEach((b, j) => {
          if (j > i && Math.min(a.right, b.right) - Math.max(a.left, b.left) > 1 &&
              Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 1) {
            problems.push(`${day}: ${parts[i].tagName} covers ${parts[j].tagName}`)
          }
        }))
        parts.forEach((part, i) => {
          const narrowest = part.type === "time" ? 100 : 60
          if (part.tagName !== "LABEL" && (boxes[i].width < narrowest || boxes[i].height < 30)) {
            problems.push(`${day}: ${part.tagName} is ${Math.round(boxes[i].width)} wide`)
          }
        })
        return problems
      })
    JS
  end

  %w[en fr].each do |locale|
    it "keeps every day's name, state and times readable in #{locale}" do
      on_phone do
        visit edit_admin_contact_info_path(info, locale: locale)
        wait_for_built_page

        expect(page).to have_css("#openingHours select[id$='_closed_all_day']", count: 7)
        expect(day_problems).to eq([])
        expect(crossing_elements).to eq([])
      end
    end
  end
end
