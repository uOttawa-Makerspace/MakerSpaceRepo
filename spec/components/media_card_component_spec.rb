# frozen_string_literal: true

require "rails_helper"

RSpec.describe MediaCardComponent, type: :component do
  def card(**options, &block)
    render_inline(described_class.new(title: "Desk Lamp", href: "/sam/1.desk-lamp", **options), &block)
  end

  it "links the title to the thing, once, as a link that covers the card" do
    card(image: "/lamp.png", text: "A lamp")

    expect(page).to have_css("a", count: 1)
    expect(page).to have_css("h2 a.stretched-link[href='/sam/1.desk-lamp']", text: "Desk Lamp")
    expect(page).to have_css(".media-card p.media-card-text", text: "A lamp")
  end

  it "draws the picture as decoration, loaded when it comes into view" do
    card(image: "/lamp.png")

    expect(page).to have_css("img.card-img-top[src='/lamp.png'][alt=''][loading='lazy']")
  end

  it "draws the logo, also as decoration, without a picture" do
    card

    expect(page).to have_css("img.card-img-top.object-fit-contain.p-4[src*='C_square'][alt='']", count: 1)
  end

  it "leaves out the text and the footer it is not given" do
    card(text: "")

    expect(page).to have_no_css("p")
    expect(page).to have_no_css(".card-footer")
  end

  it "draws the footer, whose own links it keeps" do
    card { |component| component.with_footer { '<a href="/sam">sam</a>'.html_safe } }

    expect(page).to have_css(".media-card-footer a[href='/sam']", text: "sam")
    expect(page).to have_css("a", count: 2)
  end

  MediaCardComponent::HEADINGS.each_key do |level|
    it "heads the card with an #{level}" do
      card(heading: level)

      expect(page).to have_css("#{level}.media-card-title a", text: "Desk Lamp")
      expect(page).to have_css("h1, h2, h3, h4, h5, h6", count: 1)
    end
  end

  it "raises on a heading level it does not offer" do
    expect { card(heading: :h1) }.to raise_error(KeyError)
  end

  it "shows markup in a title and a text as the characters typed" do
    render_inline(described_class.new(title: "<b>Lamp</b>", href: "/x", text: "<script>alert(1)</script>"))

    expect(page).to have_css("h2 a", text: "<b>Lamp</b>")
    expect(page).to have_css("p", text: "<script>alert(1)</script>", visible: :all)
    expect(page).to have_no_css("b, script", visible: :all)
  end
end
