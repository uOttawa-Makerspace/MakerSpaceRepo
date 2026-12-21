class Locker < ApplicationRecord
  # Rental history (and its payments) is never deleted: a locker that ever had a rental cannot be destroyed
  # (mark it not available instead).
  has_many :locker_rentals, dependent: :restrict_with_error
  # A locker someone asked for is history too (preferred_locker_id): it cannot be deleted either.
  has_many :preferred_locker_rentals, class_name: 'LockerRental', foreign_key: :preferred_locker_id,
           dependent: :restrict_with_error, inverse_of: :preferred_locker
  belongs_to :locker_size

  # Enum to handle the filter split between staff, design class students (gng), and other (general)
  enum :audience, { general: 'general', staff: 'staff', gng: 'gng' }, validate: { allow_nil: true }

  validates :specifier, uniqueness: true
  validates :locker_size, presence: true

  # Numbers first, by value ("2" before "10"), then any other names as text.
  scope :order_by_specifier,
        -> do
          order(
            Arel.sql("(specifier ~ '^[0-9]{1,18}$') DESC NULLS LAST"),
            Arel.sql("CASE WHEN specifier ~ '^[0-9]{1,18}$' THEN specifier::bigint END"),
            Arel.sql('specifier ASC NULLS LAST')
          )
        end

  # The same order for a list of specifiers already in memory.
  def self.sort_specifiers(specifiers)
    specifiers.sort_by do |specifier|
      next [2, 0, ''] if specifier.nil?

      text = specifier.to_s
      text.match?(/\A[0-9]{1,18}\z/) ? [0, text.to_i, text] : [1, 0, text]
    end
  end

  # Because :public is reserved
  scope :public_shown, -> { where(available: true) }

  # Pass an audience to filter available lockers based on the user requesting.
  # This ensures users can only request lockers designated for their user type.
  scope :available,
        ->(audience = nil) do
          lockers = where.not(
            id: joins(:locker_rentals).where(locker_rentals: { state: :active }).select(:id)
          )

          # If an audience is provided (e.g. 'staff' or 'gng'), filter the available lockers
          # Using present? prevents empty strings from accidentally filtering out everything
          lockers = lockers.where(audience: audience) if audience.present?
          lockers
        end

  scope :assigned,
        -> do
          joins(:locker_rentals).where(locker_rentals: { state: :active }).distinct
        end
end
