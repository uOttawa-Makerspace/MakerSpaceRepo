# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117171600_add_french_text_to_job_catalogue")

RSpec.describe AddFrenchTextToJobCatalogue do
  let(:conn) { ActiveRecord::Base.connection }
  let(:models) { [JobType, JobServiceGroup, JobService, JobOption] }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
  end

  def french_columns
    described_class::COLUMNS.flat_map do |table, columns|
      french = conn.columns(table).select { |c| columns.key?(c.name.to_sym) }
      french.map { |c| [table, c.name, c.sql_type, c.null, c.default] }
    end
  end

  it "adds nullable French columns with the type of their English twin and no default" do
    expect(french_columns).to contain_exactly(
      [:job_types, "name_fr", "character varying", true, nil], [:job_types, "description_fr", "text", true, nil],
      [:job_types, "comments_fr", "text", true, nil], [:job_types, "file_description_fr", "text", true, nil],
      [:job_service_groups, "name_fr", "character varying", true, nil],
      [:job_service_groups, "description_fr", "text", true, nil],
      [:job_services, "name_fr", "character varying", true, nil], [:job_services, "description_fr", "text", true, nil],
      [:job_options, "name_fr", "character varying", true, nil], [:job_options, "description_fr", "text", true, nil]
    )
  end

  it "drops only the new columns on down when no row has a French value, and adds them back on up" do
    service = create(:job_service, name: "PLA", name_fr: "")

    migrate(:down)
    begin
      expect(french_columns).to be_empty
      expect(conn.select_value("SELECT name FROM job_services WHERE id = #{service.id}")).to eq("PLA")
    ensure
      migrate(:up)
      models.each(&:reset_column_information)
    end
    expect(french_columns.size).to eq(10)
  end

  it "refuses to roll back while a catalogue row has a French value, naming the tables and changing nothing" do
    create(:job_option, name_fr: "Polissage")
    create(:job_service_group, description_fr: "Avec quoi imprimer")

    expect { migrate(:down) }
      .to raise_error(described_class::FrenchTextRecorded, /job_service_groups 1, job_options 1; export them/)
    expect(french_columns.size).to eq(10)
    expect(JobOption.last.name_fr).to eq("Polissage")
  end
end
