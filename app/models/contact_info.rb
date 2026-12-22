class ContactInfo < ApplicationRecord
  has_many :opening_hours, dependent: :destroy
  accepts_nested_attributes_for :opening_hours,
                                allow_destroy: true, # add '_destroy': true to destroy a record
                                reject_if: :untouched_new_hours?

  # What the space box sends for a space. Anything else, "3D print desk" or "007", is a label.
  SPACE_NUMBER = /\A[1-9]\d*\z/

  validate :space_exists, if: -> { space_id && space_id_changed? }

  # Periods a visitor may see: those not hidden for the whole week.
  def public_opening_hours
    opening_hours.reject(&:hidden_closed_all_week?)
  end

  # The choice of the "space" box: the number of one of the spaces, or a label typed in its place.
  # A new contact is named by the choice. A stored one has its own name field, so a space leaves
  # its name alone, and a label names it only when no other name was typed.
  def choose_space(choice)
    number = choice.to_s[SPACE_NUMBER]
    self.space_id = number
    if new_record?
      self.name = number ? Space.find_by(id: number)&.name : choice
    elsif !number && replaced_by_label?(choice)
      self.name = choice
    end
  end

  private

  def replaced_by_label?(label)
    label.present? && !(name_changed? && name.present?)
  end

  # A number that was picked from the list can be of a space deleted since.
  def space_exists
    errors.add(:base, :space_missing) unless Space.exists?(space_id)
  end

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
