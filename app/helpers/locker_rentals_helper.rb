module LockerRentalsHelper
  def locker_rental_state_display(locker_rental)
    return '' unless locker_rental

    locker_rental_state_kind = {
      'reviewing' => :neutral,
      'await_payment' => :info,
      'active' => :success,
      'cancelled' => :danger
    }

    locker_rental_state_icon = {
      'reviewing' => 'fa-solid fa-hourglass-half',
      'await_payment' => 'fa-solid fa-credit-card',
      'active' => 'fa-solid fa-circle-check',
      'cancelled' => 'fa-solid fa-circle-xmark'
    }

    kind = locker_rental_state_kind.fetch(locker_rental.state, :neutral)
    icon_class = locker_rental_state_icon[locker_rental.state]

    render BadgeComponent.new(kind: kind) do
      safe_join([(tag.i(class: "#{icon_class} me-1") if icon_class), t("lockers.state_badge.#{locker_rental.state}")])
    end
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
