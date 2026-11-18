# frozen_string_literal: true

require "rails_helper"
require "rake"

RSpec.describe "bookings:status_check", :booking_clock do
  before do
    Rails.application.load_tasks unless Rake::Task.task_defined?("bookings:status_check")
    Rake::Task["bookings:status_check"].reenable
    create(:booking_status, :pending)
    @approved_status = create(:booking_status, :approved)
  end

  let!(:behind) { create(:sub_space_booking).tap { |b| b.update_columns(booking_status_id: @approved_status.id) } }

  def run(*args) = expect { Rake::Task["bookings:status_check"].invoke(*args) }

  it "only lists without an argument" do
    run.to output(/booking #{behind.id}: status pending, booking status row approved: settle\n1 booking\(s\)/).to_stdout

    expect(behind.reload.status).to eq("pending")
  end

  it "settles and records the listed bookings with [apply]" do
    run("apply").to output(/booking #{behind.id}: status pending -> approved \(recorded\)\n1 booking\(s\) settled/).to_stdout

    expect(behind.reload.status).to eq("approved")
    expect(ActiveRecord::Base.connection.select_value("SELECT count(*) FROM sub_space_booking_status_settlements")).to eq(1)
  end

  it "refuses another argument and changes nothing" do
    run("yes").to raise_error(SystemExit)

    expect(behind.reload.status).to eq("pending")
  end
end
