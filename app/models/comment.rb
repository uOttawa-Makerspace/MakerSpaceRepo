# frozen_string_literal: true

class Comment < ApplicationRecord
  belongs_to :user
  belongs_to :repository, -> { including_hidden }
  has_many :upvotes, dependent: :destroy

  validates :content, presence: true, length: { maximum: 1000 }
end
