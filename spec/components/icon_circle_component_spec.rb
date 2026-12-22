# frozen_string_literal: true

require "rails_helper"

RSpec.describe IconCircleComponent, type: :component do
  def circle(icon = "fa-coins", **options)
    render_inline(described_class.new(icon, kind: :warning, **options))
    page.find("div.rounded-circle")
  end

  # Written out here, not read from the component, so a changed recipe fails.
  recipes = {
    soft: {
      neutral: "bg-secondary-subtle text-body-secondary",
      accent: "bg-primary-subtle text-primary",
      info: "bg-info-subtle text-info-emphasis",
      success: "bg-success-subtle text-success",
      warning: "bg-warning-subtle text-warning"
    },
    solid: { info: "bg-info text-white", success: "bg-success text-white" },
    muted: { neutral: "bg-body-secondary text-body-secondary" }
  }
  around_colour = lambda do |colour, display = "d-flex", size = "p-3 fs-4"|
    "rounded-circle #{colour} #{display} align-items-center justify-content-center #{size} flex-shrink-0"
  end

  it "has a recipe here for every kind of every look" do
    expect(described_class::LOOKS.transform_values(&:keys)).to eq(recipes.transform_values(&:keys))
  end

  recipes.each do |look, kinds|
    kinds.each do |kind, colour|
      it "draws a #{look} #{kind} circle" do
        expect(circle(kind: kind, look: look)[:class]).to eq(around_colour.call(colour))
      end
    end
  end

  it "is soft, medium and holds a solid icon that screen readers skip, unless asked otherwise" do
    element = circle

    expect(element[:class]).to eq(around_colour.call(recipes[:soft][:warning]))
    expect(element.native.attributes.keys).to eq(["class"])
    expect(element).to have_css("i.fa-solid.fa-coins[aria-hidden='true']:empty", count: 1)
    expect(element.find("i")[:class]).to eq("fa-solid fa-coins")
    expect(element.text.strip).to eq("")
  end

  {
    small: ["d-flex", "p-2 fs-5", "fa-solid fa-coins"],
    medium: ["d-flex", "p-3 fs-4", "fa-solid fa-coins"],
    large: ["d-inline-flex", "p-4 fs-1", "fa-solid fa-coins"],
    row: ["d-flex", "icon-circle-row", "fa-solid fa-coins"],
    compact: ["d-flex", "icon-circle-compact", "fa-solid fa-coins small"]
  }.each do |size, (display, classes, icon_classes)|
    it "draws the #{size} size" do
      element = circle(size: size)

      expect(element[:class]).to eq(around_colour.call(recipes[:soft][:warning], display, classes))
      expect(element.find("i")[:class]).to eq(icon_classes)
    end
  end

  it "draws the outlined icon when asked" do
    expect(circle("fa-clock", icon_style: :regular).find("i")[:class]).to eq("fa-regular fa-clock")
  end

  {
    { kind: :danger } => /has no soft kind :danger\. It knows :neutral, :accent, :info, :success, :warning\./,
    { look: :outline } => /has no look :outline\. It knows :soft, :solid, :muted\./,
    { look: :solid } => /has no solid kind :warning\. It knows :info, :success\./,
    { look: :muted } => /has no muted kind :warning\. It knows :neutral\./,
    { size: :huge } => /has no size :huge\. It knows :small, :medium, :large, :row, :compact\./,
    { icon_style: :duotone } => /has no icon style :duotone\. It knows :solid, :regular\./
  }.each do |option, message|
    it "raises for #{option}" do
      expect { circle(**option) }.to raise_error(KeyError, message)
    end
  end

  [nil, "", "coins", "fa-coins fa-spin", "fa-coins\"><script>", "fa-", "FA-COINS"].each do |icon|
    it "raises for the icon #{icon.inspect}" do
      expect { described_class.new(icon, kind: :info) }
        .to raise_error(ArgumentError, /IconCircleComponent takes a Font Awesome name/)
    end
  end

  it "takes the attributes and layout classes of a page" do
    element = circle(class: "mb-3", id: "spot", title: "Coins", data: { list_target: "icon" })

    expect(element[:class]).to end_with("flex-shrink-0 mb-3")
    expect([element[:id], element[:title], element["data-list-target"]]).to eq(["spot", "Coins", "icon"])
  end

  it "does not take a colour as a class, or an unknown option" do
    expect { circle(class: "text-danger") }.to raise_error(ArgumentError, /"text-danger" is not a layout class/)
    expect { circle(colour: "red") }.to raise_error(ArgumentError, /takes no colour\./)
  end
end
