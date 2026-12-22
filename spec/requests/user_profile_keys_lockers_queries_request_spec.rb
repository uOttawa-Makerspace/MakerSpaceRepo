# frozen_string_literal: true

require "rails_helper"

# A staff member opening a profile sees the keys the user holds and supervises (each by its keycode: the space's
# for a regular key, its own otherwise) and the user's active locker rentals. The keys' spaces and the rentals'
# lockers are read once for the page, so the number of queries does not grow with the keys or rentals.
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

  def key_links(section) = html.css("#keys-manager > div > div")[section].css("li a").map(&:text)

  def locker_cards = html.css("#profile-lockers .card-body p.fs-4").map { |p| p.text.squish }

  # Every query the page runs, the ones answered from the query cache too.
  def all_queries(&) = count_queries(cached: true, &)

  it "lists each held key by its space's keycode and each supervised key by its own" do
    held = keys!(2)
    supervised = supervised!(2)
    sign_in_as(:staff)

    get user_path(member.username)

    expect(response).to have_http_status(:ok)
    expect(key_links(0)).to match_array(held.map { |key| key.space.keycode })
    expect(key_links(1)).to match_array(supervised.map(&:custom_keycode))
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

    expect(key_links(0).size).to eq(5)
    expect(locker_cards.size).to eq(5)
    expect(many).to eq(few)
  end
end
