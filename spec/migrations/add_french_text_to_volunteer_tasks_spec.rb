# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117230200_add_french_text_to_volunteer_tasks")

RSpec.describe AddFrenchTextToVolunteerTasks do
  let(:conn) { ActiveRecord::Base.connection }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def french_columns
    conn.columns(:volunteer_tasks).select { |c| c.name.end_with?("_fr") }
        .map { |c| [c.name, c.sql_type, c.null, c.default] }
  end

  it "adds nullable French columns with the type of their English twin and no default" do
    expect(french_columns).to contain_exactly(["title_fr", "character varying", true, nil],
                                              ["description_fr", "text", true, nil])
    expect(create(:volunteer_task).reload).to have_attributes(title_fr: nil, description_fr: nil)
  end

  it "drops only the new columns on down when no task has a French text, and adds them back on up" do
    task = create(:volunteer_task, title: "Tidy", description: "Tidy the shelves", title_fr: " ")

    migrate(:down)
    begin
      expect(french_columns).to be_empty
      expect(conn.select_rows("SELECT title, description FROM volunteer_tasks WHERE id = #{task.id}"))
        .to eq([["Tidy", "Tidy the shelves"]])
    ensure
      migrate(:up)
      VolunteerTask.reset_column_information
    end
    expect(french_columns.size).to eq(2)
  end

  it "refuses to roll back while a task has a French text, changing nothing" do
    task = create(:volunteer_task, description_fr: "Ranger les étagères")

    expect { migrate(:down) }.to raise_error(described_class::FrenchTextRecorded, /1 rows with a French text/)
    expect(task.reload.description_fr).to eq("Ranger les étagères")
  end
end
