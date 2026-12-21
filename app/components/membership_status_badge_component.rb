# frozen_string_literal: true

# A membership's state in a history list: upcoming (paid, not started yet), active, revoked or expired.
class MembershipStatusBadgeComponent < ViewComponent::Base
  def initialize(membership:)
    super()
    @membership = membership
  end

  private

  def state
    return :upcoming if @membership.upcoming?
    return :active if @membership.active?

    @membership.revoked? ? :revoked : :expired
  end

  def colour_class
    { upcoming: 'text-bg-info', active: 'text-bg-success' }.fetch(state, 'text-bg-secondary')
  end
end
