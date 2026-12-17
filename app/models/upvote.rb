# frozen_string_literal: true

class Upvote < ApplicationRecord
  belongs_to :user
  belongs_to :comment, optional: true

  validates :comment_id, uniqueness: { scope: :user_id }

  def self.voted?(user_id, comment_id)
    find_by(comment_id: comment_id, user_id: user_id).present?
  end

  # What a vote on a comment is worth to the comment's author.
  REPUTATION = 2

  # Records the vote, counts it on the comment and moves the author's reputation, in the same transaction. False
  # when the user already voted on the comment: a repeated click, or two simultaneous requests of which the unique
  # index lets only one through. Nothing is counted in that case.
  def self.cast(user, comment, downvote)
    transaction do
      user.upvotes.build(comment_id: comment.id, downvote: downvote).save && count_on(comment, weight(downvote))
    end
  rescue ActiveRecord::RecordNotUnique
    false
  end

  # Changes the user's vote to +downvote+. False when there is no vote or it already is +downvote+ (a simultaneous
  # request got there first): the row is locked first, so of two requests only one changes it and counts it.
  def self.switch(user, comment, downvote)
    transaction do
      vote = user.upvotes.lock.find_by(comment_id: comment.id)
      vote.present? && vote.downvote != downvote && vote.update!(downvote: downvote) &&
        count_on(comment, 2 * weight(downvote))
    end
  end

  # Removes the user's vote of kind +downvote+. False when it is already gone or has been switched meanwhile.
  def self.retract(user, comment, downvote)
    transaction do
      vote = user.upvotes.lock.find_by(comment_id: comment.id)
      vote.present? && vote.downvote == downvote && vote.destroy.present? && count_on(comment, -weight(downvote))
    end
  end

  # An upvote counts +1 on the comment, a downvote -1.
  def self.weight(downvote)
    downvote ? -1 : 1
  end

  # Moves the comment's counter and the author's reputation (none for a deleted author) with it. If no row was
  # touched the comment is gone: the error rolls back the vote that was just changed instead of leaving it uncounted.
  def self.count_on(comment, amount)
    Comment.update_counters(comment.id, upvote: amount).positive? ||
      raise(ActiveRecord::RecordNotFound, "Comment #{comment.id} is gone; the vote was not changed")
    comment.user&.increment!(:reputation, REPUTATION * amount)
    true
  end
  private_class_method :count_on
end
