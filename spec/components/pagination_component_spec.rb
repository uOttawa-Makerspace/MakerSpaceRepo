# frozen_string_literal: true

require "rails_helper"

RSpec.describe PaginationComponent, type: :component,
  mutant_expression: ["PaginationComponent#initialize", "PaginationComponent#links?", "PaginationComponent#summary?"] do
  def pagy_for(count, page: 1, limit: 10, **options)
    request = Pagy::Request.new(request: { base_url: "http://test.host", path: "/things", params: {} }, **options)
    Pagy::Offset.new(count: count, page: page, limit: limit, request: request, **options)
  end

  it "shows the range and page links for a list of several pages" do
    render_inline(described_class.new(pagy: pagy_for(25, page: 2), noun: "things"))

    expect(page).to have_css("small.text-body-secondary", text: "Displaying 11 - 20 of 25 things")
    expect(page).to have_css("b", text: "11")
    expect(page).to have_css("nav[aria-label='Pagination'] ul.pagination li.page-item.active", text: "2")
    expect(page).to have_css("a.page-link[href='/things?page=3']", text: "3")
  end

  it "shows only the range when the list fits on one page" do
    render_inline(described_class.new(pagy: pagy_for(3), noun: "things"))

    expect(page).to have_text("Displaying 1 - 3 of 3 things")
    expect(page).to have_no_css("ul.pagination")
  end

  it "shows only the page links when no noun is given" do
    render_inline(described_class.new(pagy: pagy_for(25)))

    expect(page).to have_no_css("small")
    expect(page).to have_css("a.page-link[href='/things?page=2']")
  end

  it "shows the page links for a list of exactly two pages" do
    render_inline(described_class.new(pagy: pagy_for(11)))

    expect(page).to have_css("ul.pagination li.page-item.active", text: "1")
    expect(page).to have_css("a.page-link[href='/things?page=2']", text: "2")
  end

  it "shows no range for a blank noun" do
    render_inline(described_class.new(pagy: pagy_for(3), noun: ""))

    expect(page).to have_no_text("Displaying")
    expect(page).to have_no_css("small")
  end

  it "renders nothing for a single page without a noun" do
    render_inline(described_class.new(pagy: pagy_for(3)))

    expect(page).to have_no_css("div")
  end

  it "renders nothing past the last page, where the range would read 0 - 0" do
    render_inline(described_class.new(pagy: pagy_for(25, page: 9), noun: "things"))

    expect(page).to have_no_text("Displaying")
  end

  it "renders nothing for an empty list" do
    render_inline(described_class.new(pagy: pagy_for(0), noun: "things"))

    expect(page).to have_no_css("div")
  end

  it "renders nothing without a pagy" do
    render_inline(described_class.new(pagy: nil, noun: "things"))

    expect(page).to have_no_css("div")
  end

  it "uses the page parameter the pagy was made with" do
    render_inline(described_class.new(pagy: pagy_for(25, page_key: "page_all")))

    expect(page).to have_css("a.page-link[href='/things?page_all=2']")
  end

  it "says it in French" do
    I18n.with_locale(:fr) { render_inline(described_class.new(pagy: pagy_for(25), noun: "commandes")) }

    expect(page).to have_text("Affichage de 1 à 10 sur 25 commandes")
  end
end
