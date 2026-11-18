# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# Holds the project proposal client type, training session level, learning module track status, announcement
# audience and repository share type to the values the app writes, with a database check on each
# (ValueCheckGuard: counts first and stops, changing nothing, if a row holds another value). NULL stays allowed,
# as on every ValueCheckGuard column. No row is changed. `down` only drops the checks.
class AddValueChecksToProposalSessionTrackAnnouncementAndRepositoryColumns < ActiveRecord::Migration[8.1]
  include ValueCheckGuard

  CHECKS = {
    # The two client types the proposal form offers (ProjectProposal::CLIENT_TYPES).
    project_proposals: { client_type: ["Organization / Organisation", "Individual / Individuel"] },
    # The levels a session may hold (TrainingSession#levels).
    training_sessions: { level: %w[Beginner Intermediate Advanced] },
    # The values of the LearningModuleTrack status enum.
    learning_module_tracks: { status: ["In progress", "Completed"] },
    # Announcement::PUBLIC_GOALS.
    announcements: { public_goal: %w[volunteer regular_user staff admin all] },
    repositories: { share_type: %w[public private] }
  }.freeze

  def up = add_value_checks(CHECKS)

  def down = remove_value_checks(CHECKS)
end
