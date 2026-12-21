# frozen_string_literal: true

module ProficientProjectsHelper
  # The user's standing in a training as a badge: the highest certified level, Newbie once they
  # have started it, else Not Started. Reads the user's progress, loaded once for all trainings.
  def training_status(training_id, user)
    standing = user.training_standing(training_id)
    return certification_status(standing) if TrainingLevel.rank(standing)
    return content_tag(:span, '🐥 Newbie', class: 'text-body text-nowrap') if standing

    content_tag(:span, '🐣 Not Started', class: 'text-body-secondary text-nowrap')
  end
end
