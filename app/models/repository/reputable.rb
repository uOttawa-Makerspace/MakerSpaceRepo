# frozen_string_literal: true

class Repository
  # Reputation the members of a repository earn or lose through it (creating it, a like, a make, hiding it).
  module Reputable
    extend ActiveSupport::Concern

    # Moves the reputation of every member by amount (negative to take it back), as atomic increments. Callers
    # run it inside the transaction of the write the reputation belongs to, so the two stand or fall together.
    # Always true, so it can end a chain of writes.
    def move_members_reputation(amount)
      users.each { |member| member.increment!(:reputation, amount) }
      true
    end
  end
end
