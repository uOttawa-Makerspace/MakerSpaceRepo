# frozen_string_literal: true

require "rails_helper"

# The live streams of the staff dashboard tables and of the tap box console are for staff and admins.
RSpec.describe Turbo::StreamsChannel, type: :channel do
  let(:space) { create(:space) }

  def follow(stream, as:)
    stub_connection current_user: as
    subscribe(signed_stream_name: described_class.signed_stream_name(stream))
  end

  def streams
    {
      "the staff dashboard tables" => StaffDashboardChannel.table_stream(space.id, :en),
      "the tap box console" => "tap_box_console"
    }
  end

  ["the staff dashboard tables", "the tap box console"].each do |name|
    {
      "staff" => -> { create(:user, :staff) },
      "an admin" => -> { create(:user, :admin) },
      "an admin who views the site as staff" => -> { create(:user, :admin).preview_as("staff") }
    }.each do |who, user|
      it "streams #{name} to #{who}" do
        follow(streams[name], as: instance_exec(&user))

        expect(subscription).to be_confirmed
        expect(subscription).to have_stream_from(streams[name])
      end
    end

    {
      "a member" => -> { create(:user, :regular_user) },
      "an admin who views the site as a member" => -> { create(:user, :admin).preview_as("regular_user") },
      "nobody" => -> {}
    }.each do |who, user|
      it "refuses #{name} to #{who}" do
        follow(streams[name], as: instance_exec(&user))

        expect(subscription).to be_rejected
      end
    end
  end

  it "does not begin the subscription of someone it refuses" do
    begun = []
    allow_any_instance_of(described_class).to receive(:subscribed) { |channel| begun << channel.current_user }
    member = create(:user, :regular_user)
    staff = create(:user, :staff)

    [member, staff].each { |user| follow("tap_box_console", as: user) }

    expect(begun).to eq([staff])
  end

  it "refuses a stream name the app did not sign, for staff too" do
    stub_connection current_user: create(:user, :staff)
    subscribe(signed_stream_name: "tap_box_console")

    expect(subscription).to be_rejected
  end
end
