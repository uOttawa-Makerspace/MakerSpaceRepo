# frozen_string_literal: true

# A membership's state in a list: upcoming (paid, not started yet), active, revoked or expired; and, for the lists
# that show unpaid checkouts too (the admin user inspection), pending (checkout open) or unpaid (failed or expired).
class MembershipStatusBadgeComponent < ViewComponent::Base
  # The badge kind of each state; a state not listed is neutral.
  BADGE_KINDS = { upcoming: :info, active: :success, pending: :warning }.freeze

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

  def kind
    BADGE_KINDS.fetch(state, :neutral)
  end
end
