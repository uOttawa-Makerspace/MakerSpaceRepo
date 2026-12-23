# frozen_string_literal: true

# The "contacted" switch of a locker rental, which staff tick once they have written to the renter. A change sends the
# state of the box at once: 1 when ticked, and the 0 of the hidden field Rails writes beside it when not. It has no id,
# because one rental can be in two tables of a page, and autocomplete is off so that Firefox shows the stored mark after
# a reload, not the box as it was left.
#
# rental: the locker rental. Required.
# label: what a screen reader calls the switch. Required.
class LockerContactedSwitchComponent < ViewComponent::Base
  def initialize(rental:, label:)
    super()
    @rental = rental
    @label = label
  end

  private

  attr_reader :rental, :label
end
