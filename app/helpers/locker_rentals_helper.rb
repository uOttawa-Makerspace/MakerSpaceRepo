module LockerRentalsHelper
  # The badge kind and icon of each rental state; a state not listed is neutral, without an icon.
  STATE_BADGES = {
    'reviewing' => [:neutral, 'fa-solid fa-hourglass-half'],
    'await_payment' => [:info, 'fa-solid fa-credit-card'],
    'active' => [:success, 'fa-solid fa-circle-check'],
    'cancelled' => [:danger, 'fa-solid fa-circle-xmark']
  }.freeze

  def locker_rental_state_display(locker_rental)
    return '' unless locker_rental

    kind, icon_class = STATE_BADGES.fetch(locker_rental.state, [:neutral, nil])

    render BadgeComponent.new(kind: kind) do
      safe_join([(tag.i(class: "#{icon_class} me-1") if icon_class), t("lockers.state_badge.#{locker_rental.state}")])
    end
  end

  # What the locker inventory searches a tenant by: of a deleted account, only what its row shows.
  def locker_tenant_search_text(tenant)
    [
      tenant.name,
      staff_user_name(tenant, attribute: :username),
      DisplayUser.staff_email(tenant),
      (tenant.student_id unless tenant.deleted?)
    ].join(" ")
  end

  # How the rental was requested (general, staff, student) in the page language; blank when it was not recorded.
  def requested_as_label(locker_rental)
    return "" if locker_rental.requested_as.blank?

    t("lockers.requested_as_types.#{locker_rental.requested_as}")
  end

  # What staff should do about a HELD payment, chosen by the rental's state: "assign the locker" cannot settle a
  # payment on a rental that is already active, so those get the refund/dismiss wording.
  def held_payment_instruction(payment, rental)
    key = payment.hold_reason
    key = "#{key}_active" if rental.active? && LockerRental::SETTLEABLE_HOLD_REASONS.include?(key)
    t("lockers.held_payments.reasons.#{key}")
  end
end
