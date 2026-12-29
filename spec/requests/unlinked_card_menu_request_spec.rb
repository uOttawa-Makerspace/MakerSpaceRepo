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

  # Where a button sends, and the card it sends with it.
  def sent_by(form)
    [form["action"], form.at_css("input[name='card_number']")["value"]]
  end

  def link_to_user(user, card)
    [staff_dashboard_link_rfid_path(user_id: user.id), card.card_number]
  end

  # What the browser sends when the button is pressed.
  def press(form)
    fields = form.css("input[name]").to_h { |input| [input["name"], input["value"]] }
    method = fields.delete("_method")
    public_send(method, form["action"], params: fields)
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
      expect(link_forms.map { |form| sent_by(form) }).to eq(cards.map { |card| link_to_user(cardless, card) })
      expect(link_forms.map { |form| form.at_css("input[name='_method']")["value"] }.uniq).to eq(["put"])
      expect(link_forms.map { |form| form.at_css("button").text }).to eq(
        ["Tapped at Makerspace 1 minute ago", "Tapped at Brunsfield 2 minutes ago",
         "Tapped at Makerspace 3 minutes ago", "Tapped at unknown 4 minutes ago", "Tapped at Makerspace 5 minutes ago"]
      )
    end

    it "says there are no recent unlinked cards when none is unlinked" do
      log_in!(create(:user, :staff, space: space))

      get user_path(cardless.username)

      expect(html.at_css("#rfidUnregisterMenu").text.strip).to eq("RFID card not set")
      expect(html.at_css(".dropdown-menu .dropdown-item-text").text.strip).to eq("No recent unlinked cards")
      expect(link_forms).to be_empty
    end

    it "offers to unregister the card of a user who has one, and no card to link" do
      unlinked_card(reader, 1)
      card = create(:rfid, user: cardless)
      log_in!(create(:user, :staff, space: space))

      get user_path(cardless.username)

      expect(html.at_css("#rfidUnregisterMenu").text.strip).to eq("RFID card set")
      forms = html.css("form[action^='#{staff_dashboard_unlink_rfid_path}']")
      expect(forms.map { |form| sent_by(form) }).to eq([[staff_dashboard_unlink_rfid_path, card.card_number]])
      expect(link_forms).to be_empty
    end

    it "links the pressed card, and unregisters it again, with the number in no address" do
      card = unlinked_card(reader, 1)
      log_in!(create(:user, :staff, space: space))

      get user_path(cardless.username)
      press(link_forms.first)
      expect(card.reload.user).to eq(cardless)

      get user_path(cardless.username)
      press(html.at_css("form[action='#{staff_dashboard_unlink_rfid_path}']"))
      expect(cardless.reload.rfid).to be_nil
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

  describe "on the staff dashboard" do
    let(:staff) { create(:user, :staff, space: space) }
    let(:carded) { create(:user, :regular_user, name: "Carded Person") }

    def result_link_actions
      html.css("#table-js-search form[action^='/staff_dashboard/link_rfid']").map { |form| sent_by(form) }
    end

    def row_for(user)
      html.at_css("tr[data-user-id='#{user.id}']")
    end

    def row_link_forms(row)
      row.css("form[action^='/staff_dashboard/link_rfid']")
    end

    before do
      create(:rfid, user: carded)
      LabSession.sign_in(cardless, space)
      LabSession.sign_in(carded, space)
    end

    it "offers a signed-in user who has no card the newest unlinked cards, those seen at this space first" do
      elsewhere = unlinked_card(other_reader, 1)
      here = unlinked_card(reader, 2)
      log_in!(staff)

      get staff_dashboard_index_path

      expect(response).to have_http_status(:ok)
      row = row_for(cardless)
      expect(row.at_css("#unlinked_card_menu_#{cardless.id}").text.strip).to eq("RFID card not set")
      expect(row_link_forms(row).map { |form| sent_by(form) })
        .to eq([link_to_user(cardless, here), link_to_user(cardless, elsewhere)])
      expect(row_link_forms(row).map { |form| form.at_css("button").text }).to eq(
        ["Tapped at Makerspace 2 minutes ago", "Tapped at Brunsfield 1 minute ago"]
      )
    end

    it "offers no card to a signed-in user who has one, nor in the signed-out table" do
      unlinked_card(reader, 1)
      left = create(:user, :regular_user)
      create(:lab_session, user: left, space: space, sign_in_time: 2.hours.ago, sign_out_time: 1.hour.ago)
      log_in!(staff)

      get staff_dashboard_index_path

      expect(row_for(carded)).to be_present
      expect(row_link_forms(row_for(carded))).to be_empty
      expect(html.at_css("#signed-out-users tr[data-user-id='#{left.id}']")).to be_present
      expect(html.css("#signed-out-users form[action^='/staff_dashboard/link_rfid']")).to be_empty
    end

    it "reads the users' cards in one query however many users are signed in" do
      unlinked_card(reader, 1)
      create_list(:user, 3, :regular_user).each { |user| LabSession.sign_in(user, space) }
      log_in!(staff)

      queries = selects_on("rfids") { get staff_dashboard_index_path }

      expect(html.css("form[action^='/staff_dashboard/link_rfid']").size).to eq(4)
      # the users' cards, and the unlinked cards for the menu
      expect(queries.size).to eq(2)
    end

    it "looks no unlinked cards up when every signed-in user has a card" do
      unlinked_card(reader, 1)
      create(:rfid, user: cardless)
      log_in!(staff)

      queries = selects_on("rfids") { get staff_dashboard_index_path }

      expect(response).to have_http_status(:ok)
      expect(html.css("form[action^='/staff_dashboard/link_rfid']")).to be_empty
      # the users' cards only
      expect(queries.size).to eq(1)
    end

    it "looks no unlinked cards up for the live tables when every signed-in user has a card" do
      unlinked_card(reader, 1)
      create(:rfid, user: cardless)
      log_in!(staff)

      queries = selects_on("rfids") do
        get staff_dashboard_refresh_tables_path, headers: { "Accept" => "text/vnd.turbo-stream.html" }
      end

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("/staff_dashboard/link_rfid")
      expect(queries.size).to eq(1)
    end

    it "keeps the menu when the live tables are sent again" do
      here = unlinked_card(reader, 1)
      log_in!(staff)

      get staff_dashboard_refresh_tables_path, headers: { "Accept" => "text/vnd.turbo-stream.html" }

      expect(response).to have_http_status(:ok)
      sent = Nokogiri::HTML5.fragment(response.body).css("template").flat_map do |template|
        template.css("form[action*='link_rfid']").to_a
      end
      expect(sent.map { |form| sent_by(form) }).to eq([link_to_user(cardless, here)])
      expect(response.body.scan("/staff_dashboard/link_rfid").size).to eq(1)
    end

    it "offers the menu to the search results that have no card" do
      here = unlinked_card(reader, 1)
      log_in!(staff)

      get staff_dashboard_search_path(query: "Person")

      expect(response).to have_http_status(:ok)
      results = html.css("#table-js-search tbody tr, #table-js-search > tr")
      expect(results.size).to eq(2)
      expect(result_link_actions).to eq([link_to_user(cardless, here)])
      expect(html.at_css("#search_unlinked_card_menu_#{carded.id}")).to be_nil
      # the same person is in the table of the people inside, under the results
      expect(html.at_css("#signed-in-table #unlinked_card_menu_#{cardless.id}")).to be_present
    end

    # Everyone signed in has a card too: the table of the people inside, under the results, offers the menu as well.
    it "looks no unlinked cards up when every search result has a card, or there are none" do
      unlinked_card(reader, 1)
      create(:rfid, user: cardless)
      log_in!(staff)

      [{ query: "Carded" }, { query: "Nobody Matches This" }, { username: carded.username }].each do |params|
        queries = selects_on("rfids") { get staff_dashboard_search_path(params) }
        expect(response).to have_http_status(:ok)
        expect(queries.grep(/"rfids"."user_id" IS NULL/)).to be_empty
      end
    end

    it "offers the menu to a cardless user found by username" do
      here = unlinked_card(reader, 1)
      log_in!(staff)

      get staff_dashboard_search_path(username: cardless.username)

      expect(result_link_actions).to eq([link_to_user(cardless, here)])
    end

    it "sends a regular user away from the dashboard and its search without a menu" do
      unlinked_card(reader, 1)
      log_in!(create(:user, :regular_user))

      [staff_dashboard_index_path, staff_dashboard_search_path(query: "Person")].each do |path|
        get path
        expect(response).to redirect_to(root_path)
        expect(response.body).not_to include("link_rfid")
      end
    end

    it "sends a guest to sign in" do
      unlinked_card(reader, 1)

      [staff_dashboard_index_path, staff_dashboard_search_path(query: "Person")].each do |path|
        get path
        expect(response).to have_http_status(:redirect)
        expect(response.location).to include("/login")
        expect(response.body).not_to include("link_rfid")
      end
    end
  end
end
