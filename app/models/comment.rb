# frozen_string_literal: true

class Comment < ApplicationRecord
  include Ownable

  belongs_to :user
  belongs_to :repository, -> { including_hidden }
  has_many :upvotes, dependent: :destroy

  validates :content, presence: true, length: { maximum: 1000 }

  # What a vote on the comment is worth to its author.
  VOTE_REPUTATION = 2

  # Moves the comment's counter and the author's reputation (none for a deleted author) by +amount+ votes. If no row
  # was touched the comment is gone: the error rolls back the vote that was just changed instead of leaving it
  # uncounted. Call it inside the transaction that changes the vote.
  def count_vote(amount)
    self.class.update_counters(id, upvote: amount).positive? ||
      raise(ActiveRecord::RecordNotFound, "Comment #{id} is gone; the vote was not changed")
    user&.increment!(:reputation, VOTE_REPUTATION * amount)
    true
  end

  # Who may delete the comment: its author or an admin.
  def deletable_by?(user)
    owned_or_administered_by?(user)
  end
end
