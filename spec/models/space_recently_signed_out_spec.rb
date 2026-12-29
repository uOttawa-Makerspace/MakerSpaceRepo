# frozen_string_literal: true

require "rails_helper"

# Who the staff dashboard lists as recently signed out of a space, and in what order.
RSpec.describe "Space recently signed out users",
  type: :model,
  mutant_expression: ["Space#recently_signed_out_users", "Space#visible_lab_sessions"] do
  include ActiveSupport::Testing::TimeHelpers

  let(:now) { Time.zone.local(2026, 3, 10, 12, 0, 0) }
  let(:space) { create(:space, name: "Signed Out Lab") }
  let(:elsewhere) { create(:space, name: "Other Lab") }

  around { |example| travel_to(now) { example.run } }

  def person(number)
    create(:user, :regular_user, name: "Visitor #{number}", username: "visitor#{number}",
                                 email: "visitor#{number}@example.test")
  end

  def visit(user, signed_out:, in_space: space, signed_in: nil)
    create(:lab_session, user: user, space: in_space, sign_in_time: signed_in || (signed_out - 1.hour),
                         sign_out_time: signed_out)
  end

  it "lists signed out users, the most recent sign out first" do
    oldest = person(1)
    middle = person(2)
    newest = person(3)
    visit(middle, signed_out: now - 3.hours)
    visit(newest, signed_out: now - 1.hour)
    visit(oldest, signed_out: now - 5.hours)
    expect(space.recently_signed_out_users).to eq([newest, middle, oldest])
  end

  it "lists a user once, however many visits they ended" do
    user = person(1)
    other = person(2)
    visit(user, signed_out: now - 6.hours)
    visit(other, signed_out: now - 4.hours)
    visit(user, signed_out: now - 2.hours)
    expect(space.recently_signed_out_users).to eq([user, other])
  end

  it "lists the 20 most recent visits and drops the older ones" do
    users = (1..22).map { |n| person(n) }
    users.each_with_index { |user, index| visit(user, signed_out: now - (index + 1).minutes) }
    listed = space.recently_signed_out_users
    expect(listed).to eq(users.first(20))
    expect(listed).not_to include(users[20], users[21])
  end

  it "lists those who left at the same moment newest visit first, and keeps the 20 newest visits" do
    users = (1..22).map { |n| person(n) }
    users.each { |user| visit(user, signed_out: now - 1.minute) }
    read_rows_in_stored_order

    expect(space.recently_signed_out_users).to eq(users.last(20).reverse)
  end

  it "places a user with several visits ending at that moment by their newest one" do
    twice = person(1)
    once = person(2)
    [twice, once, twice].each { |user| visit(user, signed_out: now - 1.minute) }
    read_rows_in_stored_order

    expect(space.recently_signed_out_users).to eq([twice, once])
  end

  it "does not list a user whose visit is still running, even if an earlier visit ended" do
    inside = person(1)
    left = person(2)
    visit(inside, signed_out: now - 5.hours)
    visit(inside, signed_out: now + 2.hours, signed_in: now - 1.hour)
    visit(left, signed_out: now - 1.hour)
    expect(space.recently_signed_out_users).to eq([left])
  end

  it "does not list a user who is still signed in only through a visit that has not ended" do
    inside = person(1)
    visit(inside, signed_out: now + 1.hour, signed_in: now - 1.hour)
    expect(space.recently_signed_out_users).to be_empty
  end

  it "lists a user whose last visit ended at this very moment as not yet signed out" do
    user = person(1)
    visit(user, signed_out: now)
    expect(space.recently_signed_out_users).to be_empty
  end

  it "lists a user whose earlier visit ended before now, when another visit ends exactly now" do
    user = person(1)
    visit(user, signed_out: now - 3.hours)
    visit(user, signed_out: now, signed_in: now - 1.hour)
    expect(space.recently_signed_out_users).to eq([user])
  end

  it "ignores a visit that is running in another space" do
    user = person(1)
    visit(user, signed_out: now - 2.hours)
    visit(user, signed_out: now + 2.hours, in_space: elsewhere, signed_in: now - 1.hour)
    expect(space.recently_signed_out_users).to eq([user])
  end

  it "lists only users who signed out of this space" do
    here = person(1)
    away = person(2)
    visit(here, signed_out: now - 2.hours)
    visit(away, signed_out: now - 1.hour, in_space: elsewhere)
    expect(space.recently_signed_out_users).to eq([here])
  end

  it "hides a deleted user and keeps the others" do
    gone = person(1)
    kept = person(2)
    visit(gone, signed_out: now - 1.hour)
    visit(kept, signed_out: now - 2.hours)
    gone.soft_delete!
    expect(space.recently_signed_out_users).to eq([kept])
  end

  it "skips an ended visit that has no user and keeps the others" do
    user = person(1)
    visit(user, signed_out: now - 2.hours)
    create(:lab_session, user: nil, space: space, sign_in_time: now - 2.hours, sign_out_time: now - 1.hour)
    expect(space.recently_signed_out_users).to eq([user])
  end

  it "is empty for a space nobody visited" do
    expect(space.recently_signed_out_users).to eq([])
  end

  it "returns the users as a plain list" do
    visit(person(1), signed_out: now - 1.hour)
    expect(space.recently_signed_out_users).to be_an(Array).and all(be_a(User))
  end
end
