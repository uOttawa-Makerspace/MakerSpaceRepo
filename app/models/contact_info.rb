class ContactInfo < ApplicationRecord
  has_many :opening_hours, dependent: :destroy
  accepts_nested_attributes_for :opening_hours,
                                allow_destroy: true, # add '_destroy': true to destroy a record
                                reject_if: :untouched_new_hours?

  # Periods a visitor may see: those not hidden for the whole week.
  def public_opening_hours
    opening_hours.reject(&:hidden_closed_all_week?)
  end

  private

  # The empty block the pages offer for adding hours: no id, and nothing chosen or typed. A block
  # somebody filled in is saved or refused by OpeningHour, never left out.
  def untouched_new_hours?(attributes)
    attributes["id"].blank? &&
      attributes.except("_destroy").all? { |name, value| value.blank? || starting_day_state?(name, value) }
  end

  # "open" is what the day choices start with. Typed into a header or a footer, it is text.
  def starting_day_state?(name, value)
    value == "open" && name.to_s.match?(/closed_all_(day|week)\z/)
  end
end
