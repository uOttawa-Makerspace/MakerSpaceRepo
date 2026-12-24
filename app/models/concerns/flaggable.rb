# frozen_string_literal: true

# The flags staff put on a member. `flag_message` holds them as one text with each entry led by "; " (the flag lists
# split it there), and `flagged` says the member is flagged. Certification#update_standing! writes its demotion
# sentence into the same two columns.
#
# Each write reads the row again under its lock, so a write made at the same moment is not lost. It saves without
# validations: an account whose other fields no longer pass (older data) can still be flagged and unflagged.
module Flaggable
  extend ActiveSupport::Concern

  # A text already listed is not listed again.
  def add_flag(text)
    write_flags do
      self.flagged = true
      self.flag_message = "#{flag_message}; #{text}" unless "#{flag_message}; ".include?("; #{text}; ")
    end
  end

  # Removes the entries that are exactly this text. What stands before the first "; " is not an entry.
  def remove_flag(text)
    write_flags do
      head, *entries = flag_message.to_s.split("; ")
      if entries.delete(text)
        self.flag_message = [head, *entries].join("; ")
        self.flagged = flag_message.present?
      end
    end
  end

  def clear_flags
    write_flags { assign_attributes(flagged: false, flag_message: nil) }
  end

  private

  def write_flags
    with_lock(User::GUARD_LOCK_MODE) do
      yield
      save!(validate: false)
    end
  end
end
