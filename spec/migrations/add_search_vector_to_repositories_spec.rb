# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261215100000_add_search_vector_to_repositories")

# DDL is transactional in PostgreSQL: each example runs the migration inside its transaction.
RSpec.describe AddSearchVectorToRepositories do
  let(:connection) { ActiveRecord::Base.connection }
  let(:stored_columns) { "SELECT id, title, description, share_type, updated_at FROM repositories ORDER BY id" }

  def migrate(direction)
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }
    Repository.reset_column_information
  end

  def configurations
    connection.select_values("SELECT cfgname FROM pg_ts_config WHERE cfgname LIKE '%_unaccent' ORDER BY cfgname")
  end

  def lexemes(repository)
    connection.select_value(
      "SELECT tsvector_to_array(search_vector)::text FROM repositories WHERE id = #{repository.id}"
    )
  end

  it "goes down to the old shape and back up without changing any stored value" do
    create(:repository, title: "Découpe Laser", description: "Imprimantes 3D")
    before = connection.select_rows(stored_columns)

    migrate(:down)
    expect(connection.column_exists?(:repositories, :search_vector)).to be(false)
    expect(connection.index_exists?(:repositories, :search_vector)).to be(false)
    expect(configurations).to be_empty
    expect(connection.select_rows(stored_columns)).to eq(before)

    migrate(:up)
    expect(connection.select_rows(stored_columns)).to eq(before)
    expect(configurations).to eq(%w[english_unaccent french_unaccent])
    expect(connection.index_exists?(:repositories, :search_vector, using: :gin)).to be(true)
  end

  it "fills the column for existing rows: words without accents, in English and French stems" do
    migrate(:down)
    repository = create(:repository, title: "Découpe des imprimantes", description: "Printers")

    migrate(:up)

    expect(lexemes(repository)).to include("decoup", "imprim", "imprimant", "printer")
  end

  it "keeps the column in step with the title and description" do
    repository = create(:repository, title: "Robot Arm", description: "Servo")

    repository.update!(title: "Bras robotique")

    expect(lexemes(repository)).to include("bras", "robot")
    expect(lexemes(repository)).not_to include("arm")
  end
end
