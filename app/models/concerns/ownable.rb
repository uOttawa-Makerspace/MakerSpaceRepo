# frozen_string_literal: true

# The owner rule shared by records that belong to one user. The owner key defaults to user_id; a model whose
# owner column has another name overrides #owner_key. A record with no owner belongs to nobody, and a user
# without an id (a guest) owns nothing.
module Ownable
  extend ActiveSupport::Concern

  def owned_by?(user)
    user&.id.present? && user.id == public_send(owner_key)
  end

  def owned_or_administered_by?(user)
    owned_by?(user) || user&.admin? || false
  end

  def owned_or_staffed_by?(user)
    owned_by?(user) || user&.staff? || false
  end

  private

  def owner_key
    :user_id
  end
end
