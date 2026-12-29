# frozen_string_literal: true

require "rails_helper"

RSpec.describe UnlinkedCardMenuComponent, type: :component do
  include ActiveSupport::Testing::TimeHelpers

  let(:user) { build_stubbed(:user) }
  let(:space) { build_stubbed(:space, name: "Makerspace") }
  let(:card) { build_stubbed(:rfid, user: nil, card_number: "CARD-1", updated_at: 3.minutes.ago) }
  let(:unseen) { build_stubbed(:rfid, user: nil, card_number: "CARD-2", updated_at: 1.hour.ago) }

  around { |example| travel_to(Time.zone.local(2026, 3, 10, 14, 0)) { example.run } }

  def render_menu(**options)
    cards = [[card, space], [unseen, nil]]
    render_inline(described_class.new(user: user, cards: cards, menu_id: "menu_#{user.id}", **options))
  end

  it "puts each card in a button that links it to the user, naming where and when it was tapped" do
    render_menu

    forms = page.all("form", visible: :all)
    expect(forms.map { |form| form["action"] }).to eq(["/staff_dashboard/link_rfid?user_id=#{user.id}"] * 2)
    numbers = forms.map { |form| form.find("input[name='card_number']", visible: :all)["value"] }
    expect(numbers).to eq(%w[CARD-1 CARD-2])
    expect(page.all("button.dropdown-item", visible: :all).map { |button| button.text(:all) }).to eq(
      ["Tapped at Makerspace 3 minutes ago", "Tapped at unknown about 1 hour ago"]
    )
    expect(page).to have_css("button#menu_#{user.id}.btn-outline-danger", text: "RFID card not set")
    expect(page).to have_css(".dropdown-menu[aria-labelledby='menu_#{user.id}']", visible: :all)
  end

  it "says so when no card is unlinked, and offers none" do
    render_inline(described_class.new(user: user, cards: [], menu_id: "menu_#{user.id}"))

    expect(page).to have_css(".dropdown-menu .dropdown-item-text", text: "No recent unlinked cards", visible: :all)
    expect(page).to have_no_css("form", visible: :all)
  end

  it "has no empty-list line when it lists cards" do
    render_menu

    expect(page).to have_no_css(".dropdown-item-text", visible: :all)
  end

  it "is full size by default and small when asked" do
    render_menu
    expect(page).to have_no_css("button.btn-sm")

    render_menu(small: true)
    expect(page).to have_css("button#menu_#{user.id}.btn-sm")
  end

  it "speaks French" do
    I18n.with_locale(:fr) { render_menu }

    expect(page).to have_css("button#menu_#{user.id}", text: "Carte RFID non configurée")
    expect(page.all("button.dropdown-item", visible: :all).map { |button| button.text(:all) }).to eq(
      ["Passée à Makerspace il y a 3 minutes", "Passée à lieu inconnu il y a environ une heure"]
    )
  end
end
