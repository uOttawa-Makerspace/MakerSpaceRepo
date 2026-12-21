# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117220100_add_french_text_to_proficient_projects")

RSpec.describe AddFrenchTextToProficientProjects do
  let(:conn) { ActiveRecord::Base.connection }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def french_columns
    conn.columns(:proficient_projects).select { |c| c.name.end_with?("_fr") }
        .map { |c| [c.name, c.sql_type, c.null, c.default] }
  end

  it "adds nullable French columns with the type of their English twin and no default" do
    expect(french_columns).to contain_exactly(["title_fr", "character varying", true, nil],
                                              ["description_fr", "text", true, nil])
    expect(create(:proficient_project).reload).to have_attributes(title_fr: nil, description_fr: nil)
  end

  it "drops only the new columns on down when no project has a French text, and adds them back on up" do
    project = create(:proficient_project, title: "Cutting", description: "<p>Cut</p>", title_fr: " ")

    migrate(:down)
    begin
      expect(french_columns).to be_empty
      expect(conn.select_rows("SELECT title, description FROM proficient_projects WHERE id = #{project.id}"))
        .to eq([["Cutting", "<p>Cut</p>"]])
    ensure
      migrate(:up)
      ProficientProject.reset_column_information
    end
    expect(french_columns.size).to eq(2)
  end

  it "refuses to roll back while a project has a French text, changing nothing" do
    project = create(:proficient_project, description_fr: "<p>Découpe</p>")

    expect { migrate(:down) }.to raise_error(described_class::FrenchTextRecorded, /1 rows with a French text/)
    expect(project.reload.description_fr).to eq("<p>Découpe</p>")
  end
end
