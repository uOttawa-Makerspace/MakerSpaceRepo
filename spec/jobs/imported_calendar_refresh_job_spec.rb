# frozen_string_literal: true

require "rails_helper"

RSpec.describe ImportedCalendarRefreshJob do
  include ActiveJob::TestHelper

  let(:space) { create(:space) }
  let(:staff) { create(:user, :staff) }
  let(:body) do
    ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//spec//EN", "BEGIN:VEVENT", "UID:a@ics.test",
     "DTSTAMP:20270101T000000Z", "DTSTART:20270115T150000Z", "DTEND:20270115T160000Z", "SUMMARY:Busy", "END:VEVENT",
     "END:VCALENDAR"].join("\r\n")
  end

  def link(name) = "https://cal.example/private/#{name}.ics"
  def stub_link(name) = stub_request(:get, link(name)).to_return(body: body)

  def calendar(name, **attributes) = StaffNeededCalendar.create!(space: space, calendar_url: link(name), **attributes)
  def linked(user, name) = StaffExternalUnavailability.create!(user: user, ics_url: link(name))

  before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

  it "downloads each distinct link of the spaces and of current staff once" do
    calendar("hours")
    calendar("shared")
    StaffNeededCalendar.create!(space: space, calendar_url: "")
    linked(staff, "staff")
    linked(create(:user, :admin), "shared")
    linked(create(:user, :regular_user), "former")
    deleted = create(:user, :staff)
    linked(deleted, "deleted")
    deleted.update_columns(deleted: true)
    stubs = %w[hours shared staff].map { |name| stub_link(name) }

    described_class.perform_now

    expect(stubs).to all(have_been_requested.once)
    expect(a_request(:get, /former|deleted/)).not_to have_been_made
  end

  it "goes on after a link that fails or raises, and logs hosts only" do
    %w[down broken fine].each { |name| calendar(name) }
    stub_request(:get, link("down")).to_return(status: 500)
    stub_request(:get, link("broken")).to_raise(SocketError)
    fine = stub_link("fine")
    logged = []
    allow(Rails.logger).to receive(:error) { |message| logged << message }

    described_class.perform_now

    expect(fine).to have_been_requested.once
    expect(logged).to eq(["ICS parse error for cal.example: SocketError"])
  end

  it "downloads only the links of the space, or of the staff member, it is asked for" do
    calendar("hours")
    StaffNeededCalendar.create!(space: create(:space), calendar_url: link("elsewhere"))
    linked(staff, "mine")
    linked(create(:user, :staff), "theirs")
    hours = stub_link("hours")
    mine = stub_link("mine")

    described_class.perform_now(space_id: space.id)
    expect(hours).to have_been_requested.once
    expect(mine).not_to have_been_requested
    expect(a_request(:get, link("elsewhere"))).not_to have_been_made

    described_class.perform_now(user_id: staff.id)
    expect(mine).to have_been_requested.once
    expect(a_request(:get, link("theirs"))).not_to have_been_made
  end

  it "never runs twice at once, whatever it was asked for" do
    jobs = [described_class.new, described_class.new(user_id: staff.id), described_class.new(space_id: space.id)]
    keys = jobs.map(&:concurrency_key)

    expect(keys.uniq).to eq(["ImportedCalendarRefreshJob/all"])
    expect(described_class.concurrency_limit).to eq(1)
  end

  describe "run twice" do
    it_behaves_like "a job that is safe to run twice" do
      before do
        calendar("hours")
        stub_link("hours")
      end

      let(:run_job) { -> { described_class.perform_now } }
      let(:stored_state) { -> { ImportedCalendar.kept(ImportedCalendar.body_key(link("hours"))) } }
    end
  end
end
