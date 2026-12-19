# frozen_string_literal: true

require "rails_helper"

RSpec.describe DeletedAccountBadgeComponent, type: :component do
  it "marks a deleted account" do
    render_inline(described_class.new(user: build_stubbed(:user, deleted: true)))

    expect(page).to have_css("span.badge", text: "Deleted")
  end

  it "says it in French" do
    I18n.with_locale(:fr) { render_inline(described_class.new(user: build_stubbed(:user, deleted: true))) }

    expect(page).to have_css("span.badge", text: "Supprimé")
  end

  it "renders nothing for a live account" do
    render_inline(described_class.new(user: build_stubbed(:user, deleted: false)))

    expect(page).to have_no_css("span")
  end
end
