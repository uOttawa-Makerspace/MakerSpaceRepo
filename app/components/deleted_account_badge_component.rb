# frozen_string_literal: true

# Marks a soft-deleted account on the admin user pages, which list deleted accounts beside live ones.
# Renders nothing for a live account.
class DeletedAccountBadgeComponent < ViewComponent::Base
  def initialize(user:)
    super()
    @user = user
  end

  def render?
    @user.deleted?
  end
end
