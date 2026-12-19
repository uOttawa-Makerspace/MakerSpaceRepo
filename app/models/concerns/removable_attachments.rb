# frozen_string_literal: true

# Removing the photos and files a user ticked on an edit form. The form sends their ids, as a list
# or comma-joined in one value; anything that is not an id matches nothing.
#
# Only the record's own rows are looked up, so an id of another record's photo or file removes
# nothing. Each row is destroyed: Active Storage deletes its stored file only after the surrounding
# transaction commits (so a refused edit keeps every file), and keeps a file another record still
# uses (a revision shares its original proposal's files).
module RemovableAttachments
  extend ActiveSupport::Concern

  # The ids in a ticked value: "3,4," and ["3", "4"] both give [3, 4].
  def self.ticked_ids(ticked)
    Array(ticked).flat_map { |value| value.to_s.split(",") }.map(&:strip).compact_blank.map(&:to_i)
  end

  # Removes the rows of `association` (photos, files, or an attachments association) whose ids were ticked.
  def remove_ticked(association, ticked)
    public_send(association).unscope(:order).where(id: RemovableAttachments.ticked_ids(ticked)).find_each(&:destroy)
  end
end
