class ProjectKit < ApplicationRecord
  include DisplayUser

  belongs_to :user, optional: true
  display_user_for :user
  belongs_to :proficient_project, optional: true
  # Only when the holder is set: a kit outlives its holder's account, which the default scope no longer finds, and
  # must still be saved (marked delivered).
  validates :user, presence: true, if: :holder_to_check?
  validates :proficient_project, presence: true

  private

  def holder_to_check?
    new_record? || will_save_change_to_user_id?
  end
end
