# frozen_string_literal: true

require "rails_helper"

# An end date picked in the staff locker forms (a date field sending "YYYY-MM-DD") means the rental is owned
# through the end of that day in Toronto, on every form that sends one: assign (create), send to checkout,
# assign now and move or extend. A submitted value with a time of day is stored as sent.
RSpec.describe "Locker rental end date picked as a day", type: :request,
  mutant_expression: "LockerRentalsController*" do
  include ActiveSupport::Testing::TimeHelpers

  let(:staff) { create(:user, :staff) }
  let(:tenant) { create(:user, :regular_user) }
  let(:locker) { create(:locker) }
  let(:now) { Time.zone.local(2026, 12, 1, 10, 0) }
  let(:end_of_picked_day) { "2026-12-21T04:59:59.999999Z" }

  def stored_end(rental) = rental.reload.owned_until.utc.iso8601(6)

  around { |example| travel_to(now) { example.run } }

  before do
    LockerOption.where(name: [LockerOption::LOCKER_PRODUCT_LINK, LockerOption::LOCKERS_ENABLED]).delete_all
    LockerOption.lockers_enabled = true
    allow(ShopifyAPI::Clients::Graphql::Admin).to receive(:new).and_raise("no Shopify call is expected")
    post login_authentication_path, params: { username_email: staff.username, password: "asa32A353#" }
  end

  it "assigns through the assign form until the end of the picked day, still owned at 21:00 that day",
    mutant_expression: "LockerRentalsController#create" do
    post locker_rentals_path, params: { locker_rental: {
      state: "active", requested_as: "staff", rented_by_id: tenant.id, locker_id: locker.id, owned_until: "2026-12-20"
    } }
    rental = LockerRental.order(:id).last
    expect(stored_end(rental)).to eq(end_of_picked_day)
    travel_to(Time.zone.local(2026, 12, 20, 21, 0))
    expect(rental).not_to be_expired
  end

  it "keeps the time of a submitted value that has one", mutant_expression: "LockerRentalsController#create" do
    post locker_rentals_path, params: { locker_rental: {
      state: "active", requested_as: "staff", rented_by_id: tenant.id, locker_id: locker.id,
      owned_until: "2026-12-20 10:15:00"
    } }
    expect(stored_end(LockerRental.order(:id).last)).to eq("2026-12-20T15:15:00.000000Z")
  end

  it "sends to checkout until the end of the picked day", mutant_expression: "LockerRentalsController#update" do
    rental = create(:locker_rental, rented_by: tenant)
    patch locker_rental_path(rental), params: {
      expected_state: "reviewing", locker_rental: { state: "await_payment", locker_id: locker.id, owned_until: "2026-12-20" }
    }
    expect(rental.reload).to be_await_payment
    expect(stored_end(rental)).to eq(end_of_picked_day)
  end

  it "assigns now until the end of the picked day", mutant_expression: "LockerRentalsController#update" do
    rental = create(:locker_rental, rented_by: tenant)
    patch locker_rental_path(rental), params: {
      expected_state: "reviewing", locker_rental: { state: "active", locker_id: locker.id, owned_until: "2026-12-20" }
    }
    expect(rental.reload).to be_active
    expect(stored_end(rental)).to eq(end_of_picked_day)
  end

  it "moves or extends an active rental until the end of the picked day",
    mutant_expression: "LockerRentalsController#update" do
    rental = create(:locker_rental, :active, rented_by: tenant, owned_until: Time.zone.local(2026, 12, 5, 0, 0))
    patch locker_rental_path(rental), params: {
      expected_state: "active", locker_rental: { state: "active", locker_id: rental.locker_id, owned_until: "2026-12-20" }
    }
    expect(stored_end(rental)).to eq(end_of_picked_day)
  end

  def older_rental_stored_at_start_of(day)
    create(:locker_rental, :active, rented_by: tenant).tap do |rental|
      rental.update_columns(owned_until: day.in_time_zone, notified_of_cancellation_at: now, contacted_for_clearance: true)
      ActionMailer::Base.deliveries.clear
    end
  end

  def move!(rental, day)
    perform_enqueued_jobs do
      patch locker_rental_path(rental), params: {
        expected_state: "active", locker_rental: { state: "active", locker_id: rental.locker_id, owned_until: day }
      }
    end
  end

  it "keeps an older rental stored at the start of the day as it is when saved again with the same day",
    mutant_expression: "LockerRentalsController#update" do
    rental = older_rental_stored_at_start_of(Date.new(2026, 12, 20))
    move!(rental, "2026-12-20")
    expect(stored_end(rental)).to eq("2026-12-20T05:00:00.000000Z")
    expect(rental).to have_attributes(notified_of_cancellation_at: now, contacted_for_clearance: true)
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it "moves an older rental to the end of a different picked day, clears the notice and mails the renter",
    mutant_expression: "LockerRentalsController#update" do
    rental = older_rental_stored_at_start_of(Date.new(2026, 12, 20))
    move!(rental, "2026-12-22")
    expect(stored_end(rental)).to eq("2026-12-23T04:59:59.999999Z")
    expect(rental).to have_attributes(notified_of_cancellation_at: nil, contacted_for_clearance: false)
    expect(ActionMailer::Base.deliveries.map(&:subject)).to eq(["Your locker rental for Locker #{rental.locker.specifier} has been modified"])
  end

  it "keeps a rental ending at the term end as stored when saved again with the same day",
    mutant_expression: "LockerRentalsController#update" do
    rental = create(:locker_rental, :active, rented_by: tenant, owned_until: Semester.current.end_of_term)
    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs do
      patch locker_rental_path(rental), params: {
        expected_state: "active",
        locker_rental: { state: "active", locker_id: rental.locker_id, owned_until: Semester.current.end_of_term.to_date.iso8601 }
      }
    end
    expect(stored_end(rental)).to eq("2027-01-01T04:59:59.999999Z")
    expect(ActionMailer::Base.deliveries).to be_empty
  end

  it "shows the picked day again in the date field", mutant_expression: "LockerRentalsController#show" do
    rental = create(:locker_rental, :active, rented_by: tenant, owned_until: "2026-12-20")
    get locker_rental_path(rental)
    expect(response.body).to match(/id="owned_until_assign"[^>]*value="2026-12-20"|value="2026-12-20"[^>]*id="owned_until_assign"/)
  end
end
