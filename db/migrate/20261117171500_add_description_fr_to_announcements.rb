# frozen_string_literal: true

# Announcements can carry a French text (description_fr) beside the English one, which stays in
# description. Additive: one nullable column with no default and no backfill; a blank French text
# shows the English one.
class AddDescriptionFrToAnnouncements < ActiveRecord::Migration[8.1]
  # Raised by #down while an announcement has a French text: dropping the column would lose it.
  class FrenchTextRecorded < StandardError; end

  def up
    add_column :announcements, :description_fr, :text
  end

  # Refuses while any announcement has a French text (a blank one is not text); otherwise drops only the new column.
  def down
    recorded = select_value("SELECT COUNT(*) FROM announcements WHERE btrim(description_fr) <> ''").to_i
    if recorded.positive?
      raise FrenchTextRecorded,
            "announcements holds #{recorded} rows with a French text; export them before rolling back, " \
            "nothing was changed"
    end

    remove_column :announcements, :description_fr
  end
end
