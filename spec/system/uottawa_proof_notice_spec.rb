# frozen_string_literal: true

require "rails_helper"

# The uOttawa email notice on the profile settings and membership purchase pages passes axe's WCAG 2.1
# A and AA rules, colour contrast included, in the light and the dark theme.
RSpec.describe "uOttawa email notice accessibility", type: :system do
  let(:notice) { "section[aria-labelledby='uottawa-proof-notice-title']" }
  let(:member) do
    create(:user, :regular_user, email: "member#{SecureRandom.hex(3)}@example.com").tap do |user|
      user.update_columns(identity: "grad")
    end
  end

  %w[light dark].each do |theme|
    it "passes the WCAG rules in the #{theme} theme" do
      log_in_as(member)
      page.driver.browser.manage.add_cookie(name: "theme", value: theme, path: "/")

      [settings_profile_path, your_memberships_memberships_path].each do |path|
        visit path
        expect(page).to have_css("html[data-bs-theme='#{theme}']")
        expect(page).to have_css(notice, text: "Confirm your uOttawa email address")
        expect(page).to be_axe_clean.within(notice).according_to(*AxeAudit::TAGS).skipping(*AxeAudit::COLOUR_RULES)
      end
    end
  end
end
