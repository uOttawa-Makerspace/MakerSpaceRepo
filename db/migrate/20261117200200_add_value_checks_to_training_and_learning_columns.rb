# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# Holds the project level, training requirement, question, learning module and exam columns to the values the app
# writes, with a database check on each (ValueCheckGuard: counts first and stops, changing nothing, if a row holds
# another value). No row is changed. `down` only drops the checks.
class AddValueChecksToTrainingAndLearningColumns < ActiveRecord::Migration[8.1]
  include ValueCheckGuard

  LEVELS = %w[Beginner Intermediate Advanced].freeze
  # 'General' stays allowed on purpose where the forms offer the training levels
  # (TrainingSession.return_levels).
  TRAINING_LEVELS = (%w[General] + LEVELS).freeze

  CHECKS = {
    proficient_projects: { level: TRAINING_LEVELS },
    training_requirements: { level: TRAINING_LEVELS },
    proficient_project_sessions: { level: LEVELS },
    questions: { level: LEVELS },
    # The integers of the scorm_status enum (pending, processing, ready, failed).
    learning_modules: { level: TRAINING_LEVELS, scorm_status: [0, 1, 2, 3] },
    exams: { status: ["not started", "incomplete", "passed", "failed"] }
  }.freeze

  def up = add_value_checks(CHECKS)

  def down = remove_value_checks(CHECKS)
end
