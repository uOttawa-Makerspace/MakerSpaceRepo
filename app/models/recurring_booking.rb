# frozen_string_literal: true

class RecurringBooking < ApplicationRecord
  has_many :sub_space_bookings, dependent: :destroy

  # An occurrence that was refused, and why (a SubSpaceBooking::Refusal).
  Refused = Data.define(:booking, :refusal)

  # Books the occurrences of a series for the user, all of them or none. The block checks one occurrence and
  # returns a SubSpaceBooking::Refusal, or nil to let it be saved. Every occurrence is checked and saved inside
  # one transaction, so each check sees the series' earlier occurrences. Returns the Refused
  # occurrences; when there are any, nothing is saved (the transaction is rolled back).
  def self.book_all(bookings, by:)
    series = new
    refused = []
    # requires_new: the Rollback below must undo this series even when a caller already holds a transaction
    transaction(requires_new: true) do
      bookings.each do |booking|
        refusal = yield(booking) || booking.save_booked_by(by, recurring_booking: series)
        refused << Refused.new(booking: booking, refusal: refusal) if refusal
      end
      raise ActiveRecord::Rollback if refused.any?
    end
    refused
  end
end
