# frozen_string_literal: true

require "rails_helper"

RSpec.describe CreatedRowsMark do
  def connected_to(database)
    config = instance_double(ActiveRecord::DatabaseConfigurations::HashConfig, database: database)
    allow(ActiveRecord::Base).to receive(:connection_db_config).and_return(config)
  end

  it "refuses to delete anything on a database that is not a test database" do
    mark_ids(Setting)
    connected_to("makerspacerepo")

    expect { delete_created_since_mark(Setting) }
      .to raise_error('Refusing to delete rows: "makerspacerepo" is not a test database.')
  end

  it "deletes the rows created since the mark on a test database" do
    kept = Setting.create!(key: "created-rows-mark-kept", value: "1")
    mark_ids(Setting)
    Setting.create!(key: "created-rows-mark-new", value: "1")

    delete_created_since_mark(Setting)

    expect(Setting.pluck(:id)).to eq([kept.id])
  end
end
