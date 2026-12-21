# frozen_string_literal: true

# A membership's state in a list: upcoming (paid, not started yet), active, revoked or expired; and, for the lists
# that show unpaid checkouts too (the admin user inspection), pending (checkout open) or unpaid (failed or expired).
class MembershipStatusBadgeComponent < ViewComponent::Base
  COLOUR_CLASSES = { upcoming: 'text-bg-info', active: 'text-bg-success', pending: 'text-bg-warning' }.freeze

  def initialize(membership:)
    super()
    @membership = membership
  end

  private

  def state
    return :upcoming if @membership.upcoming?
    return :active if @membership.active?
    return :pending if @membership.pending?
    return :revoked if @membership.revoked?

    @membership.paid? ? :expired : :unpaid
  end

  def colour_class
    COLOUR_CLASSES.fetch(state, 'text-bg-secondary')
  end
end
