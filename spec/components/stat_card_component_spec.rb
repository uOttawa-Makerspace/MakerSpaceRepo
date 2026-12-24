# frozen_string_literal: true

require "rails_helper"

RSpec.describe StatCardComponent, type: :component do
  def card(**options)
    render_inline(described_class.new(label: "Hours", value: 12, icon: "fa-clock", kind: :info, **options))
    page.find("div.card")
  end

  it "reads as its label and its value, without headings" do
    element = card

    expect(element.text.squish).to eq("Hours: 12")
    expect(element).to have_no_css("h1, h2, h3, h4, h5, h6, [role='heading']")
    expect(element).to have_css("span.d-block.h6.text-body-secondary.text-uppercase.fw-semibold.small.mb-1",
                                exact_text: "Hours:")
    expect(element).to have_css("span.d-block.h2.fw-bold.text-body-emphasis.mb-0", exact_text: "12")
    expect(element).to have_css("span.h6 > span.visually-hidden", exact_text: ":")
  end

  it "draws the card with its icon in a circle of its kind, after the words" do
    element = card

    expect(element[:class]).to eq("card border rounded-3 shadow-sm bg-body h-100")
    expect(element).to have_css(
      "div.card-body > div.rounded-circle.bg-info-subtle.text-info-emphasis.icon-circle-medium.fs-4 " \
      "> i.fa-solid.fa-clock"
    )
    expect(element.find(".card-body")[:class])
      .to eq("card-body p-3 p-md-4 d-flex align-items-center justify-content-between gap-2")
  end

  it "puts the icon above the words on a phone when asked" do
    expect(card(icon_position: :above_on_phone).find(".card-body")[:class]).to eq(
      "card-body p-3 p-md-4 d-flex flex-column-reverse flex-sm-row align-items-start align-items-sm-center " \
      "justify-content-between gap-2"
    )
  end

  {
    success: "text-success", warning: "text-warning-emphasis", neutral: "text-body-emphasis"
  }.each do |value_kind, colour|
    it "writes a #{value_kind} value in #{colour}" do
      expect(card(value_kind: value_kind)).to have_css("span.h2.#{colour}", exact_text: "12")
    end
  end

  it "draws the outlined icon when asked" do
    expect(card(icon_style: :regular)).to have_css("i.fa-regular.fa-clock")
  end

  it "takes a short text, a decimal or zero as its value" do
    ["None yet", BigDecimal("13.5"), 0].each do |value|
      expect(card(value: value).find("span.h2").text).to eq(value.to_s)
    end
  end

  it "escapes the label and the value" do
    hostile = "<script>alert(1)</script> & <b>x</b>"
    element = card(label: hostile, value: hostile)

    expect(element).to have_no_css("script, b")
    expect([element.find("span.h6").text, element.find("span.h2").text]).to eq(["#{hostile}:", hostile])
  end

  {
    { value_kind: :danger } => /has no value kind :danger\. It knows :neutral, :success, :warning\./,
    { icon_position: :left } => /has no icon position :left\. It knows :after, :above_on_phone\./,
    { kind: :danger } => /has no soft kind :danger\./,
    { icon_style: :duotone } => /has no icon style :duotone\./
  }.each do |option, message|
    it "raises for #{option}" do
      expect { card(**option) }.to raise_error(KeyError, message)
    end
  end

  it "puts the page's attributes and layout classes on the card" do
    element = card(class: "mb-3", id: "hours", data: { list_target: "card" })

    expect(element[:class]).to eq("card border rounded-3 shadow-sm bg-body h-100 mb-3")
    expect([element[:id], element["data-list-target"]]).to eq(["hours", "card"])
  end

  it "does not take a colour as a class, or an unknown option" do
    expect { card(class: "bg-danger") }.to raise_error(ArgumentError, /"bg-danger" is not a layout class/)
    expect { card(footer: "x") }.to raise_error(ArgumentError, /StatCardComponent takes no footer\./)
  end
end
