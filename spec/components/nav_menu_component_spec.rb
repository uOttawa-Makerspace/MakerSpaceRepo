# frozen_string_literal: true

require "rails_helper"

RSpec.describe NavMenuComponent, type: :component do
  def menu(**options)
    render_inline(described_class.new(id: "area-menu", label: "Spaces", **options)) do |component|
      component.with_link("Teams", "/teams")
      component.with_divider
      component.with_button("Sign Out", "/logout", method: :delete)
    end
  end

  def toggle = page.find("li.nav-item.dropdown > a#area-menu", visible: :all)

  it "draws a bar item whose link opens the list and names it" do
    menu

    expect(page).to have_css("a#area-menu.nav-link.dropdown-toggle[href='#'][role='button']", text: "Spaces")
    expect(page).to have_css("a[data-bs-toggle='dropdown'][aria-haspopup='true'][aria-expanded='false']")
    expect(page).to have_css("li > div.dropdown-menu[aria-labelledby='area-menu']", visible: :all)
  end

  it "lists links, dividers and posting buttons in the order they were added" do
    menu

    entries = page.all(".dropdown-menu > *", visible: :all)
    expect(entries.map(&:tag_name)).to eq(%w[a div form])
    expect(page).to have_css("a.dropdown-item[href='/teams']", text: "Teams", visible: :all)
    expect(page).to have_css("div.dropdown-divider", visible: :all)
    expect(page).to have_css("form[action='/logout'] button.dropdown-item", text: "Sign Out", visible: :all)
    expect(page).to have_css("form input[name='_method'][value='delete']", visible: :all)
  end

  it "passes a link's own options to it" do
    render_inline(described_class.new(id: "m", label: "PowerBI")) do |component|
      component.with_link("Visitors", "https://example.test/", target: :_blank, rel: "noopener")
    end

    expect(page).to have_css("a.dropdown-item[target='_blank'][rel='noopener']", text: "Visitors", visible: :all)
  end

  it "is not drawn without entries" do
    render_inline(described_class.new(id: "m", label: "Empty"))

    expect(page).to have_no_css("li, a, div", visible: :all)
  end

  it "draws a picture and its name in place of the label" do
    render_inline(described_class.new(id: "m")) do |component|
      component.with_picture { "<b>Kim</b>".html_safe }
      component.with_link("Profile", "/kim")
    end

    expect(page).to have_css("a#m.d-flex.align-items-center.gap-1 > b", text: "Kim")
  end

  it "shows markup in a label and a link as the characters typed" do
    render_inline(described_class.new(id: "m", label: "<i>x</i>")) { |c| c.with_link("<b>y</b>", "/y") }

    expect(page).to have_css("a#m", text: "<i>x</i>")
    expect(page).to have_css("a.dropdown-item", text: "<b>y</b>", visible: :all)
    expect(page).to have_no_css("i, b", visible: :all)
  end

  it "leaves the address out when it has none" do
    menu(href: nil)

    expect(toggle["href"]).to be_nil
  end

  { start: false, end: true }.each do |align, lined_up_with_end|
    it "lines the list up with the #{align} of the link" do
      menu(align: align)

      expect(page.has_css?(".dropdown-menu.dropdown-menu-end", visible: :all)).to be(lined_up_with_end)
    end
  end

  { main: "px-xxxl-2", area: "px-xxl-2" }.each do |bar, spacing|
    it "spaces the link for the #{bar} bar" do
      menu(bar: bar)

      expect(toggle[:class].split).to include("px-xl-1", spacing)
    end
  end

  it "keeps a text link on one line, without the picture's styles" do
    menu

    classes = toggle[:class].split
    expect(classes).to include("text-nowrap")
    expect(classes).not_to include("d-flex")
  end

  it "raises without an id" do
    expect { described_class.new(label: "Spaces") }.to raise_error(ArgumentError, /id/)
  end

  it "takes a page's own attributes on the item" do
    menu(class: "ms-auto", data: { list: "bar" })

    expect(page).to have_css("li.nav-item.dropdown.ms-auto[data-list='bar']")
  end

  %i[align bar].each do |option|
    it "raises on a #{option} it does not offer" do
      expect { menu(option => :other) }.to raise_error(KeyError, /\b#{option}\b/)
    end
  end
end
