class SubSpace < ApplicationRecord
  belongs_to :space
  has_many :sub_space_bookings, dependent: :restrict_with_error, foreign_key: :sub_space_id

  validates :name, presence: true

  # The room as lists name it: the space's name alone when the room is named after it, else "Space - Room".
  def display_name
    name == space.name ? space.name : "#{space.name} - #{name}"
  end
end
