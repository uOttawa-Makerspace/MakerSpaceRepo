# frozen_string_literal: true

require "rails_helper"

RSpec.describe RolePreviewBannerComponent, type: :component do
  it "renders nothing for a user who previews no role" do
    render_inline(described_class.new(user: build_stubbed(:user, :admin)))

    expect(page).to have_no_css("section")
  end

  it "names the previewed role and offers the exit button" do
    render_inline(described_class.new(user: build_stubbed(:user, :admin).preview_as("staff")))

    expect(page).to have_css("section.alert[aria-labelledby='role-preview-banner-title']")
    expect(page).to have_css("#role-preview-banner-title", text: "You are viewing the site as staff.")
    expect(page).to have_text("Nothing can be changed while previewing.")
    expect(page).to have_text("Programs (volunteer, development, teams) still follow your own account.")
    expect(page).to have_css("form[action='/role_preview'] input[name='_method'][value='delete']", visible: :all)
    expect(page).to have_button("Exit preview")
  end

  it "words the banner in French" do
    I18n.with_locale(:fr) do
      render_inline(described_class.new(user: build_stubbed(:user, :admin).preview_as("regular_user")))
    end

    expect(page).to have_text("Vous consultez le site en tant qu'utilisateur régulier.")
    expect(page).to have_text("Les programmes (bénévolat, développement, équipes) restent ceux de votre compte.")
    expect(page).to have_button("Quitter l'aperçu")
  end
end
