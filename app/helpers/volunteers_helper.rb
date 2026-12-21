# frozen_string_literal: true

module VolunteersHelper
  # A training level (stored in English, such as "Beginner") in the current language; an unknown level as stored.
  def training_level_name(level)
    TrainingLevel.label(level)
  end
end
