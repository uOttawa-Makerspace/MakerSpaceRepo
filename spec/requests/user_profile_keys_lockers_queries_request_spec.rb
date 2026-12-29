# frozen_string_literal: true

require "rails_helper"

# A staff member opening a profile sees the keys the user holds and supervises and the user's active locker
# rentals. An admin sees each key by its keycode (the space's for a regular key, its own otherwise), linked to
# the key's page; other staff see its number, with the space of a regular key or the kind of any other. The keys'
# spaces and the rentals' lockers are read once for the page, so the number of queries does not grow with the
# keys or rentals.
RSpec.describe "Profile page keys and lockers",
  type: :request,
  mutant_expression: ["UsersController*", "UsersController#show"] do
  let(:member) { create(:user, :regular_user) }

  def keys!(count)
    Array.new(count) do
      create(:key, :regular_key_type, user: member, supervisor: create(:user, :staff), space: create(:space), status: :held)
    end
  end

  def supervised!(count)
    holder = create(:user, :regular_user)
    Array.new(count) { create(:key, :keycard_key_type, user: holder, supervisor: member, status: :held) }
  end

  def rentals!(count) = Array.new(count) { create(:locker_rental, :active, rented_by: member) }

  def html = Nokogiri::HTML(response.body)

  def key_section(section) = html.css("#keys-manager > div > div")[section]

  def key_items(section) = key_section(section).css("li").map { |li| li.text.squish }

  def key_links(section) = key_section(section).css("li a").map { |a| [a.text, a["href"]] }

  def locker_cards = html.css("#profile-lockers .card-body p.fs-4").map { |p| p.text.squish }

  # Every query the page runs, the ones answered from the query cache too.
  def all_queries(&) = count_queries(cached: true, &)

  it "gives an admin each held key by its space's keycode and each supervised key by its own, linked" do
    held = keys!(2)
    supervised = supervised!(2)
    sign_in_as(:admin)

    get user_path(member.username)

    expect(response).to have_http_status(:ok)
    expect(key_links(0)).to match_array(held.map { |key| [key.space.keycode, admin_key_path(key.id)] })
    expect(key_links(1)).to match_array(supervised.map { |key| [key.custom_keycode, admin_key_path(key.id)] })
  end

  {
    "en" => ["Key #%d, %s", "Keycard #%d", "Sub master #%d"],
    "fr" => ["Clé n° %d, %s", "Carte d'accès n° %d", "Passe partiel n° %d"]
  }.each do |locale, (regular, keycard, sub_master)|
    it "gives other staff each key by its number and its space or kind, with no link or keycode (#{locale})" do
      held = keys!(2)
      supervised = supervised!(2)
      master = create(:key, :sub_master_key_type, user: supervised.first.user, supervisor: member, status: :held,
                                                  number: supervised.first.number)
      sign_in_as(:staff)

      get user_path(member.username, locale: locale)

      expect(response).to have_http_status(:ok)
      expect(key_items(0)).to match_array(held.map { |key| format(regular, key.number, key.space.name) })
      expect(key_items(1)).to match_array(
        [*supervised.map { |key| format(keycard, key.number) }, format(sub_master, master.number)]
      )
      expect(key_links(0) + key_links(1)).to be_empty
      (held.map { |key| key.space.keycode } + [*supervised, master].map(&:custom_keycode)).each do |code|
        expect(response.body).not_to include(code)
      end
    end
  end

  def headings = html.css("#keys-manager h5").map { |h| h.text.squish }

  {
    "en" => ["List of Keys owned by %s:", "List of Keys being supervised by %s:", "None"],
    "fr" => ["Clés détenues par %s :", "Clés supervisées par %s :", "Aucune"]
  }.each do |locale, (owned, supervised, none)|
    it "heads the two key lists and says when one is empty (#{locale})" do
      sign_in_as(:staff)

      get user_path(member.username, locale: locale)

      expect(headings).to eq([format(owned, member.name), format(supervised, member.name)])
      expect(html.css("#keys-manager > div > div").map { |part| part.text.squish }).to all(end_with(none))
    end
  end

  it "shows each active rental's locker" do
    rentals = rentals!(2)
    sign_in_as(:staff)

    get user_path(member.username)

    expect(locker_cards).to match_array(rentals.map { |r| "#{I18n.t('lockers.locker')} ##{r.locker.specifier}" })
  end

  it "reads the keys' spaces and the rentals' lockers in a number of queries that does not grow with them" do
    keys!(2)
    supervised!(2)
    rentals!(2)
    sign_in_as(:staff)
    get user_path(member.username) # warm up (caches, constants)
    few = all_queries { get user_path(member.username) }
    keys!(3)
    supervised!(3)
    rentals!(3)
    many = all_queries { get user_path(member.username) }

    expect(key_items(0).size).to eq(5)
    expect(locker_cards.size).to eq(5)
    expect(many).to eq(few)
  end
end
