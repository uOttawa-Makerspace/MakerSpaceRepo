# frozen_string_literal: true

require "rails_helper"

RSpec.describe LinkMenuComponent, type: :component do
  def menu(**options)
    render_inline(described_class.new(label: "Newest", id: "sort-menu", **options)) do |component|
      component.with_link("Newest", "/list?sort=newest", current: true)
      component.with_link("Most Likes", "/list?sort=most_likes")
    end
  end

  it "draws a button with the chosen value that names the list of links" do
    menu

    expect(page).to have_css("button#sort-menu[data-bs-toggle='dropdown'][aria-expanded='false']", text: "Newest")
    expect(page).to have_css("ul.dropdown-menu[aria-labelledby='sort-menu'] li", count: 2)
    expect(page.all("li a", visible: :all).map { |a| [a.text, a["href"]] })
      .to eq([["Newest", "/list?sort=newest"], ["Most Likes", "/list?sort=most_likes"]])
  end

  it "marks the current link for the eye and for a screen reader, and no other" do
    menu

    expect(page).to have_css("a.dropdown-item.active[aria-current='true']", text: "Newest", count: 1, visible: :all)
    expect(page).to have_css("a.dropdown-item:not(.active):not([aria-current])", text: "Most Likes", visible: :all)
  end

  { start: false, end: true }.each do |align, lined_up_with_end|
    it "lines the list up with the #{align} of the button" do
      menu(align: align)

      expect(page.has_css?("ul.dropdown-menu.dropdown-menu-end", visible: :all)).to be(lined_up_with_end)
    end
  end

  it "raises on a side it does not offer" do
    expect { menu(align: :middle) }.to raise_error(KeyError)
  end

  it "shows markup in a label and a link as the characters typed" do
    render_inline(described_class.new(label: "<i>x</i>", id: "m")) { |c| c.with_link("<b>y</b>", "/y") }

    expect(page).to have_css("button", text: "<i>x</i>")
    expect(page).to have_css("a", text: "<b>y</b>", visible: :all)
    expect(page).to have_no_css("i, b", visible: :all)
  end
end
