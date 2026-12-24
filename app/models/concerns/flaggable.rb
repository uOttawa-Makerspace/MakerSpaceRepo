# frozen_string_literal: true

# The flags staff put on a member. `flag_message` holds them as one text with each entry led by "; " (the flag lists
# split it there), and `flagged` says the member is flagged. Certification#update_standing! writes its demotion
# sentence into the same two columns.
#
# Every flag added or removed here is recorded in the change history (AdminChange) with `by`, who did it. The
# demotion sentence has its own row there, written by Certification#update_standing!.
#
# Each write reads the row again under its lock, so a write made at the same moment is not lost. It saves without
# validations: an account whose other fields no longer pass (older data) can still be flagged and unflagged.
module Flaggable
  extend ActiveSupport::Concern

  # Staff remove the flags on another account. Nobody removes their own, an admin included.
  def flags_removable_by?(actor)
    actor.staff? && [nil, id].exclude?(actor.id)
  end

  # A text already listed is not listed again.
  def add_flag(text, by:)
    write_flags(:flag_added, by) do
      self.flagged = true
      self.flag_message = "#{flag_message}; #{text}" unless "#{flag_message}; ".include?("; #{text}; ")
      [text]
    end
  end

  # Removes the entries that are exactly this text. What stands before the first "; " is not an entry.
  def remove_flag(text, by:)
    write_flags(:flag_removed, by) do
      head, *entries = flag_message.to_s.split("; ")
      if entries.delete(text)
        self.flag_message = [head, *entries].join("; ")
        self.flagged = flag_message.present?
      end
      [text]
    end
  end

  def clear_flags(by:)
    write_flags(:flag_removed, by) do
      cleared = flag_texts
      assign_attributes(flagged: false, flag_message: nil)
      cleared
    end
  end

  private

  # The block changes the flags and returns the texts it added or removed. A history row is written only when
  # the member's flags differ afterwards.
  def write_flags(action, by)
    with_lock(User::GUARD_LOCK_MODE) do
      before = flag_state
      texts = yield
      save!(validate: false)
      record_change!(action, by, flags: texts) unless flag_state == before
    end
  end

  def flag_state
    [flagged.present?, flag_texts]
  end

  # Every text in flag_message, what stands before the first "; " included.
  def flag_texts
    flag_message.to_s.split("; ").compact_blank
  end
end
