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
end
