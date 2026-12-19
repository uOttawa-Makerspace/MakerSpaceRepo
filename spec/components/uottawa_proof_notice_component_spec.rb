# frozen_string_literal: true

require "rails_helper"

RSpec.describe UottawaProofNoticeComponent, type: :component do
  it "renders nothing for an account that does not need the notice" do
    render_inline(described_class.new(user: build_stubbed(:user, identity: "community_member")))

    expect(page).to have_no_css("section")
  end

  it "names the region by its title and keeps the icon away from screen readers" do
    user = build_stubbed(:user, identity: "grad", email: "a@example.com")
    render_inline(described_class.new(user: user))

    expect(page).to have_css("section.alert[aria-labelledby='uottawa-proof-notice-title']")
    expect(page).to have_css("#uottawa-proof-notice-title", text: "Confirm your uOttawa email address")
    expect(page).to have_css("i[aria-hidden='true']", visible: :all)
    expect(page).to have_text("you are a graduate student at uOttawa")
  end
end
