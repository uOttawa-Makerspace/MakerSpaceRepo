# frozen_string_literal: true

class Comment < ApplicationRecord
  belongs_to :user
  belongs_to :repository, -> { including_hidden }
  has_many :upvotes, dependent: :destroy

  validates :content, presence: true, length: { maximum: 1000 }

  # Who may delete the comment: its author or an admin.
  def deletable_by?(user)
    user.admin? || (user_id.present? && user_id == user.id)
  end
end
