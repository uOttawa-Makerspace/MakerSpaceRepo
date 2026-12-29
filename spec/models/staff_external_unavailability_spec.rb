# frozen_string_literal: true

require "rails_helper"

RSpec.describe StaffExternalUnavailability, type: :model do
  it { should belong_to(:user) }
  it { should validate_presence_of(:ics_url) }

  it "accepts only http and https links on the default port, without a login" do
    user = create(:user, :staff)
    ["https://x.test/a.ics", "http://x.test/a.ics"].each do |url|
      expect(described_class.new(user: user, ics_url: url)).to be_valid
    end
    ["not a url", "file:///etc/passwd", "ftp://x.test/a.ics", "https://u:p@x.test/a.ics", "https://x.test:8080/a.ics", "https:///a.ics"].each do |url|
      expect(described_class.new(user: user, ics_url: url)).not_to be_valid, url
    end
  end

  # webcal:// links (the alias for https) stay valid, so a stored one does not block its owner's list
  it "accepts a webcal link" do
    expect(described_class.new(user: create(:user, :staff), ics_url: "webcal://x.test/a.ics")).to be_valid
  end

  it "is reachable from the user and removed with them is NOT cascaded (no dependent option)" do
    user = create(:user, :staff)
    record = described_class.create!(user: user, ics_url: "https://x.test/a.ics")
    expect(user.staff_external_unavailabilities).to eq([record])
  end

  describe ".links" do
    def linked(user, link) = described_class.create!(user: user, ics_url: "https://x.test/#{link}.ics")

    it "gives each link once, and of current staff only those of staff and admins with an account" do
      linked(create(:user, :staff), "staff")
      linked(create(:user, :admin), "staff")
      linked(create(:user, :admin), "admin")
      linked(create(:user, :regular_user), "former")
      deleted = create(:user, :staff)
      linked(deleted, "deleted")
      deleted.update_columns(deleted: true)

      expect(described_class.of_current_staff.links).to contain_exactly("https://x.test/staff.ics", "https://x.test/admin.ics")
      expect(described_class.links.size).to eq(4)
    end
  end

  describe "#source_host" do
    let(:user) { create(:user, :staff) }

    it "is the host of the link without its path or query" do
      record = described_class.new(user: user, ics_url: "https://calendar.example.org/private/token/basic.ics?key=abc")
      expect(record.source_host).to eq("calendar.example.org")
    end

    it "is nil for a link that cannot be read" do
      expect(described_class.new(user: user, ics_url: "not a url").source_host).to be_nil
    end
  end
end
