# frozen_string_literal: true

require "rails_helper"

# The Certifications tab of a member's own profile, as the member uses it.
RSpec.describe "Profile certifications tab for its member", type: :system do
  it "shows the member their certificate when they open the tab" do
    member = create(:user, :regular_user)
    training = create(:training, name_en: "Laser cutting")
    trainer = create(:user, :staff, name: "Sam Trainer")
    session = create(:training_session, training: training, level: "Beginner", user: trainer)
    certification = Certification.create!(user: member, training_session: session, level: "Beginner")

    log_in_as(member, to: user_path(member.username))
    find("#certifications-tab").click

    within "#certifications-manager" do
      expect(page).to have_css("tbody tr", count: 1)
      expect(page).to have_link(href: badge_path(certification.badge_param))
      expect(page).to have_css("tbody td", text: "Sam Trainer")
      expect(page).to have_css("tbody td", text: certification.created_at.strftime("%B %d, %Y"))
    end
  end

  it "keeps the table inside a phone window, where it scrolls to the date" do
    member = create(:user, :regular_user)
    training = create(:training, name_en: "Shop Fundamentals and Workshop Safety")
    session = create(:training_session, training: training, level: "Beginner", user: create(:user, :staff))
    Certification.create!(user: member, training_session: session, level: "Beginner")
    resize_to_phone

    log_in_as(member, to: user_path(member.username))
    find("#certifications-tab").click
    expect(page).to have_css("#certifications-manager.show tbody tr")

    fits, wider, reached = page.evaluate_script(<<~JS)
      (() => {
        const box = document.querySelector("#certifications-manager table").parentElement
        const right = (element) => Math.floor(element.getBoundingClientRect().right)
        const fits = right(box) <= document.documentElement.clientWidth
        const wider = box.scrollWidth > box.clientWidth
        box.scrollLeft = box.scrollWidth
        return [fits, wider, right(box.querySelector("tbody td:last-child")) <= right(box)]
      })()
    JS
    expect(fits).to be(true), "the table's box is wider than the window"
    expect(wider).to be(true), "the table fits without scrolling, so this proves nothing"
    expect(reached).to be(true), "the date cannot be scrolled into view"
  end
end
