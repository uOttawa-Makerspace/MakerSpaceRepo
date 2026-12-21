# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117171500_add_description_fr_to_announcements")

RSpec.describe AddDescriptionFrToAnnouncements do
  let(:conn) { ActiveRecord::Base.connection }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def column = conn.columns(:announcements).find { |c| c.name == "description_fr" }

  it "adds a nullable text column with no default, leaving existing announcements without a French text" do
    expect(column).to have_attributes(sql_type: "text", null: true, default: nil)
    expect(create(:announcement).reload.description_fr).to be_nil
  end

  it "drops only the new column on down when no announcement has a French text, and adds it back on up" do
    announcement = create(:announcement, description: "Workshop tonight", description_fr: " ")

    migrate(:down)
    begin
      expect(column).to be_nil
      expect(conn.select_value("SELECT description FROM announcements WHERE id = #{announcement.id}"))
        .to eq("Workshop tonight")
    ensure
      migrate(:up)
      Announcement.reset_column_information
    end
    expect(column).to be_present
  end

  it "refuses to roll back while an announcement has a French text, changing nothing" do
    announcement = create(:announcement, description_fr: "Atelier ce soir")

    expect { migrate(:down) }.to raise_error(described_class::FrenchTextRecorded, /1 rows with a French text/)
    expect(announcement.reload.description_fr).to eq("Atelier ce soir")
  end
end
