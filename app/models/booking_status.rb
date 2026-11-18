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

  # The booking status the row with this id stands for, or nil (no id, no such row, or a row that is none of the
  # three). Read for every booking a page shows, so the ids are kept in memory: rows are never renamed or reused,
  # and an id not yet known reloads the map once.
  def self.status_for_id(id)
    return if id.nil?

    @statuses_by_id = statuses_by_id unless @statuses_by_id&.key?(id)
    @statuses_by_id[id]
  end

  def self.statuses_by_id = pluck(:id, :name).to_h { |id, name| [id, STATUSES[name]] }
  private_class_method :statuses_by_id

  # The ids of the rows standing for these booking statuses, as a subquery.
  def self.ids_for(*statuses) = where(name: STATUSES.invert.values_at(*statuses)).select(:id)
end
