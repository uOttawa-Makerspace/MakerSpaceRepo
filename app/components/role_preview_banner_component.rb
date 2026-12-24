# frozen_string_literal: true

# Shown on every page while an admin previews the site as another role (RolePreview): which role is
# previewed, that nothing can be changed meanwhile, that the programs stay the admin's own
# (User#volunteer? and the like look at memberships, not at the role), and the button that ends the
# preview. Renders nothing for anyone else.
class RolePreviewBannerComponent < ViewComponent::Base
  def initialize(user:)
    @user = user
  end

  def render?
    user.previewing_role?
  end

  private

  attr_reader :user

  def as_role
    RolePreview.as_role(user.previewed_role)
  end
end
