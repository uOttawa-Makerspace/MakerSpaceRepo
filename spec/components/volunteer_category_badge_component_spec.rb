# frozen_string_literal: true

require "rails_helper"

RSpec.describe VolunteerCategoryBadgeComponent, type: :component do
  def badge(category)
    render_inline(described_class.new(category: category))
    page.find("span.badge", visible: :all)
  end

  let(:classes) do
    "badge bg-body-secondary text-body-secondary border border-secondary-subtle small text-uppercase"
  end

  it "names a known category in the page language" do
    expect(badge("Events").text).to eq("Events")
    expect(I18n.with_locale(:fr) { badge("Events").text }).to eq("Événements")
    expect(badge("Events")[:class]).to eq(classes)
  end

  it "shows any other category as stored, capitalised" do
    expect(badge("laser cutting").text).to eq("Laser cutting")
  end

  # Bootstrap hides an empty badge (.badge:empty), so not even a space may go inside.
  it "puts nothing inside the badge of a task with no category, so no grey box is drawn" do
    expect(badge("").native.children).to be_empty
    expect(badge(nil).native.children).to be_empty
  end
end
