class BookingStatus < ApplicationRecord
  # A status that bookings still use cannot be destroyed; nothing is deleted or cleared.
  has_many :sub_space_bookings, dependent: :restrict_with_error
  has_many :sub_space_booking_statuses, dependent: :restrict_with_error
  validates :name, presence: true, uniqueness: true

  # The booking `status` value (SubSpaceBooking.statuses) each reference row stands for, by the row's name. Every
  # mapping between the two, in Ruby or SQL, is built from this.
  STATUSES = { "Pending" => "pending", "Approved" => "approved", "Declined" => "declined" }.freeze

  # The three reference rows, looked up by name each time they are needed. A
  # class-level constant would be read while the class loads, which is before
  # the rows exist on a fresh database.
  def self.pending = find_by!(name: "Pending")
  def self.approved = find_by!(name: "Approved")
  def self.declined = find_by!(name: "Declined")

  # The booking status this row stands for, or nil for a row that is none of the three (a booking given one is
  # refused by its validation, or by the database's NOT NULL when written without validations).
  def status = STATUSES[name]

  # The ids of the rows standing for these booking statuses, as a subquery.
  def self.ids_for(*statuses) = where(name: STATUSES.invert.values_at(*statuses)).select(:id)
end
