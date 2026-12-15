# frozen_string_literal: true

require "rails_helper"

# The menu staff use to link one of the newest unlinked cards to a user who has no
# card: on the user's profile page, and on the staff dashboard rows. Each entry is
# a button that sends the card number and the user to the staff dashboard's link
# action; the entry says where the card was last tapped and how long ago.
RSpec.describe "Unlinked card menu", type: :request do
  let(:space) { create(:space, name: "Makerspace") }
  let(:other_space) { create(:space, name: "Brunsfield") }
  let(:reader) { create(:pi_reader, space: space) }
  let(:other_reader) { create(:pi_reader, space: other_space) }
  let(:cardless) { create(:user, :regular_user, name: "Cardless Person") }

  around { |example| travel_to(Time.zone.local(2026, 3, 10, 14, 0)) { example.run } }

  def unlinked_card(reader_or_mac, minutes_ago)
    mac = reader_or_mac.respond_to?(:pi_mac_address) ? reader_or_mac.pi_mac_address : reader_or_mac
    create(:rfid, user: nil, mac_address: mac, updated_at: minutes_ago.minutes.ago)
  end

  def html
    Nokogiri::HTML(response.body)
  end

  def link_forms
    html.css("form[action^='/staff_dashboard/link_rfid']")
  end

  def link_path(user, card)
    staff_dashboard_link_rfid_path(user_id: user.id, card_number: card.card_number)
  end

  describe "on the profile page" do
    it "lists the five newest unlinked cards, newest first, each linking that card to the profile's user" do
      cards = [unlinked_card(reader, 1), unlinked_card(other_reader, 2), unlinked_card(reader, 3),
               unlinked_card("de:ad:be:ef:00:01", 4), unlinked_card(reader, 5)]
      unlinked_card(reader, 6)
      create(:rfid, user: create(:user, :regular_user), mac_address: reader.pi_mac_address, updated_at: Time.current)
      log_in!(create(:user, :staff, space: space))

      get user_path(cardless.username)

      expect(response).to have_http_status(:ok)
      expect(html.at_css("#rfidUnregisterMenu").text.strip).to eq("RFID card not set")
      expect(html.at_css(".dropdown-header").text).to eq("Recent non-registered cards")
      expect(link_forms.map { |form| form["action"] }).to eq(cards.map { |card| link_path(cardless, card) })
      expect(link_forms.map { |form| form.at_css("input[name='_method']")["value"] }.uniq).to eq(["put"])
      expect(link_forms.map { |form| form.at_css("button").text }).to eq(
        ["Tapped at Makerspace 1 minute ago", "Tapped at Brunsfield 2 minutes ago", "Tapped at Makerspace 3 minutes ago",
         "Tapped at unknown 4 minutes ago", "Tapped at Makerspace 5 minutes ago"]
      )
    end

    it "shows an empty menu when no card is unlinked" do
      log_in!(create(:user, :staff, space: space))

      get user_path(cardless.username)

      expect(html.at_css("#rfidUnregisterMenu").text.strip).to eq("RFID card not set")
      expect(link_forms).to be_empty
    end

    it "offers to unregister the card of a user who has one, and no card to link" do
      unlinked_card(reader, 1)
      card = create(:rfid, user: cardless)
      log_in!(create(:user, :staff, space: space))

      get user_path(cardless.username)

      expect(html.at_css("#rfidUnregisterMenu").text.strip).to eq("RFID card set")
      expect(html.css("form[action='#{staff_dashboard_unlink_rfid_path(card_number: card.card_number)}']").size).to eq(1)
      expect(link_forms).to be_empty
    end

    it "shows no card menu to a regular user" do
      unlinked_card(reader, 1)
      log_in!(create(:user, :regular_user))

      get user_path(cardless.username)

      expect(response).to have_http_status(:ok)
      expect(html.at_css("#rfidUnregisterMenu")).to be_nil
      expect(link_forms).to be_empty
    end
  end
end
