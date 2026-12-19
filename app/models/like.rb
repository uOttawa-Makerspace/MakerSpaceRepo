# frozen_string_literal: true

class Like < ApplicationRecord
  belongs_to :user
  belongs_to :repository, -> { including_hidden }, optional: true

  validates :repository_id, uniqueness: { scope: :user_id }

  # What a like is worth to each member of the repository.
  REPUTATION = 5

  # Gives the like, counts it on the repository and gives every member the reputation, in the same transaction.
  # False when the user already liked the repository: a repeated click, or two simultaneous requests of which the
  # unique index lets only one through. Nothing is counted in that case.
  def self.give(repository, user)
    transaction do
      repository.likes.build(user_id: user.id).save && count_on(repository, 1) &&
        repository.move_members_reputation(REPUTATION)
    end
  rescue ActiveRecord::RecordNotUnique
    false
  end

  # Takes the like back, with its count and the members' reputation. False when there is none (already taken back
  # by a simultaneous request): the row is locked first, so of two requests only one removes it and counts it.
  def self.take_back(repository, user)
    transaction do
      like = repository.likes.lock.find_by(user_id: user.id)
      like.present? && like.destroy.present? && count_on(repository, -1) &&
        repository.move_members_reputation(-REPUTATION)
    end
  end

  # Moves the repository's counter. If no row was touched the repository is gone: the error rolls back the like
  # that was just changed instead of leaving it uncounted.
  def self.count_on(repository, amount)
    Repository.update_counters(repository.id, like: amount).positive? ||
      raise(ActiveRecord::RecordNotFound, "Repository #{repository.id} is gone; the like was not changed")
  end
  private_class_method :count_on
end
