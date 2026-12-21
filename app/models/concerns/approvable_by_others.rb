# frozen_string_literal: true

# For a record that belongs to a user (`user_id`) and needs someone's approval: the person it belongs to may not
# approve it, an admin included.
module ApprovableByOthers
  extend ActiveSupport::Concern

  # A user without an id (a guest, `User.new`) is refused too, so two unsaved records with no owner can never match.
  def approvable_by?(user)
    user.id.present? && user_id != user.id
  end
end
