# frozen_string_literal: true

require "rails_helper"

RSpec.describe VolunteerSpaceBadgeComponent, type: :component do
  def badge(name, **options)
    render_inline(described_class.new(space: name && Space.new(name: name), **options))
    page.find("span.badge")
  end

  let(:shape) { "d-inline-flex align-items-center gap-1 py-1 px-2" }

  ["makerspace", "STEM Makerspace annex"].each do |name|
    it "draws #{name} with a cube in the accent colour, its name capitalised" do
      element = badge(name)

      expect(element[:class])
        .to eq("badge bg-primary-subtle text-primary border border-primary-subtle small #{shape}")
      expect(element).to have_css("i.fa-solid.fa-cube + span", text: name.capitalize)
    end
  end

  it "draws another space with a factory in the warning colour" do
    element = badge("brunsfield centre")

    expect(element[:class])
      .to eq("badge bg-warning-subtle text-warning-emphasis border border-warning-subtle small #{shape}")
    expect(element).to have_css("i.fa-solid.fa-industry + span", text: "Brunsfield centre")
  end

  it "says General, with the factory, when there is no space" do
    element = badge(nil)

    expect(element).to have_css("i.fa-industry + span", text: "General")
  end

  it "says the fallback it is given when there is no space" do
    expect(badge(nil, fallback: "Space").text.squish).to eq("Space")
  end

  it "keeps the normal text size when small is false" do
    expect(badge("Makerspace", small: false)[:class])
      .to eq("badge bg-primary-subtle text-primary border border-primary-subtle #{shape}")
  end

  it "escapes the space's name" do
    element = badge("<b>x</b>")

    expect(element).to have_no_css("b")
    expect(element.text.squish).to eq("<b>x</b>")
  end
end
