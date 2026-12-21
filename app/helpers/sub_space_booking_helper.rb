module SubSpaceBookingHelper
  # The room's booking rules, as phrases that follow the room's name on its calendar.
  def booking_rules(room)
    rules = []
    if room.maximum_booking_duration.present?
      rules << t("sub_space_booking.rules.maximum_duration", hours: room.maximum_booking_duration)
    end
    if room.maximum_booking_hours_per_week.present?
      rules << t("sub_space_booking.rules.weekly_hours", hours: room.maximum_booking_hours_per_week)
    end
    rules << t("sub_space_booking.rules.public_by_default") if room.default_public
    rules << booking_approval_rule(room) if room.approval_required
    rules
  end

  # One booking of a recurring series as the approval modal lists it: its day, and its start and end times.
  def booking_series_label(booking)
    t("sub_space_booking.recurring_modal.date_label",
      day: l(booking.start_time, format: :booking_series_day),
      from: l(booking.start_time, format: :booking_series_clock),
      to: l(booking.end_time, format: :booking_series_clock))
  end

  private

  def booking_approval_rule(room)
    if room.max_automatic_approval_hour.present?
      t("sub_space_booking.rules.approval_with_automatic", hours: room.max_automatic_approval_hour)
    else
      t("sub_space_booking.rules.approval_required")
    end
  end
end
