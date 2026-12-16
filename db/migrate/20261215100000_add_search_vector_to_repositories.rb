# frozen_string_literal: true

# Repository search matches words, in English and in French, instead of comparing the whole title or description
# with the query. Two text search configurations fold accents before stemming (english_unaccent and
# french_unaccent: copies of english and french whose words with accents go through unaccent first), and a stored
# generated column holds each repository's words from both: the title at weight A, the description at weight B.
# A GIN index serves the search.
#
# The column is computed by PostgreSQL from title and description; no stored value is changed. Adding it rewrites
# the repositories table under an exclusive lock: about 0.3 s for the 2,579 rows of a recent backup. Lock waits are
# bounded so a busy table fails the migration instead of queueing requests behind it.
#
# down drops the index, the column and the two configurations, which leaves the table as before (rehearsed on a
# copy of a recent backup: 2,579 rows and a checksum of every other column the same before up, after up and after
# down; a schema-only dump after down the same as before up).
class AddSearchVectorToRepositories < ActiveRecord::Migration[8.1]
  CONFIGURATIONS = { "english_unaccent" => "english", "french_unaccent" => "french" }.freeze

  SEARCH_VECTOR = CONFIGURATIONS.keys.map do |configuration|
    "setweight(to_tsvector('public.#{configuration}'::regconfig, coalesce(title, '')), 'A') || " \
      "setweight(to_tsvector('public.#{configuration}'::regconfig, coalesce(description, '')), 'B')"
  end.join(" || ")

  def up
    execute "SET LOCAL lock_timeout = '5s'"
    CONFIGURATIONS.each do |configuration, language|
      execute "CREATE TEXT SEARCH CONFIGURATION public.#{configuration} (COPY = pg_catalog.#{language})"
      execute "ALTER TEXT SEARCH CONFIGURATION public.#{configuration} " \
              "ALTER MAPPING FOR word, hword, hword_part WITH public.unaccent, pg_catalog.#{language}_stem"
    end
    add_column :repositories, :search_vector, :virtual, type: :tsvector, as: SEARCH_VECTOR, stored: true
    add_index :repositories, :search_vector, using: :gin
  end

  def down
    execute "SET LOCAL lock_timeout = '5s'"
    remove_index :repositories, :search_vector, using: :gin
    remove_column :repositories, :search_vector
    CONFIGURATIONS.each_key { |configuration| execute "DROP TEXT SEARCH CONFIGURATION public.#{configuration}" }
  end
end
