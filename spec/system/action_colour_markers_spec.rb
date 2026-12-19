# frozen_string_literal: true

require "rails_helper"

# Links, hovers and selected states use the orange text colour (--mr-color-action-text), chips and
# secondary buttons a neutral grey, and filled actions the brand orange, in both themes. Pinned as
# computed styles on the pages that drew these in teal or blue.
RSpec.describe "Action colour markers", type: :system, skip_bullet: true do
  let(:admin) { create(:user, :admin) }
  let(:action_text) { { "light" => "rgb(196, 60, 31)", "dark" => "rgb(255, 107, 74)" } }

  def style_of(selector, property)
    page.evaluate_script("getComputedStyle(document.querySelector(#{selector.to_json}))[#{property.to_json}]")
  end

  def open_page(path, theme)
    page.driver.browser.manage.add_cookie(name: "theme", value: theme, path: "/")
    visit path
    expect(page).to have_css("html[data-bs-theme='#{theme}'] footer")
  end

  before { log_in_as(admin) }

  %w[light dark].each do |theme|
    it "marks the current settings page in the orange text colour, #{theme} theme" do
      open_page(settings_profile_path, theme)
      expect(style_of(".setting-side-panel .active-link", "borderLeftColor")).to eq(action_text.fetch(theme))
    end

    it "draws certification chips grey with body text, #{theme} theme" do
      user = create(:user, :regular_user_with_certifications)
      open_page(admin_user_path(user), theme)
      chip = {
        "light" => ["rgb(233, 236, 239)", "rgb(33, 37, 41)"], "dark" => ["rgb(52, 58, 64)", "rgb(222, 226, 230)"]
      }
      expect(%w[backgroundColor color].map { |p| style_of("span.certification", p) }).to eq(chip.fetch(theme))
    end

    it "shows the reader's vote in the orange text colour and the other arrow muted, #{theme} theme" do
      owner = create(:user, :regular_user)
      repository = create(:repository, owner: owner, users: [owner])
      comment = create(:comment, repository: repository, user: owner, username: owner.username)
      create(:upvote, user: admin, comment: comment, downvote: false)
      open_page(repository_path(owner.username, repository.id), theme)
      muted = { "light" => "rgb(112, 112, 112)", "dark" => "rgb(160, 160, 160)" }
      expect(style_of(".comment-upvote button.voted", "color")).to eq(action_text.fetch(theme))
      expect(style_of(".comment-upvote button:not(.voted)", "color")).to eq(muted.fetch(theme))
    end
  end

  it "fills the room buttons with the brand orange and bold large white text" do
    create(:sub_space, name: "Room A")
    open_page(resources_path, "light")
    expect(%w[backgroundColor color fontWeight].map { |p| style_of(".room-pill", p) })
      .to eq(["rgb(226, 72, 41)", "rgb(255, 255, 255)", "700"])
    expect(style_of(".room-pill", "fontSize").to_f).to be >= 18.66
  end

  it "fills the volunteer hours edit button with the secondary grey and white text in the dark theme" do
    create(:volunteer_hour, :not_processed, user: admin)
    open_page(volunteer_hours_path, "dark")
    expect(%w[backgroundColor color].map { |p| style_of(".visit-button", p) })
      .to eq(["rgb(112, 112, 112)", "rgb(255, 255, 255)"])
  end
end
