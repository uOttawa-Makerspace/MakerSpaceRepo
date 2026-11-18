# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# Holds the repository hidden reason, project proposal, team and help request columns to the values the app writes,
# with a database check on each (ValueCheckGuard: counts first and stops, changing nothing, if a row holds another
# value). No row is changed. `down` only drops the checks.
class AddValueChecksToProjectAndHelpColumns < ActiveRecord::Migration[8.1]
  include ValueCheckGuard

  CHECKS = {
    # The integers of the Repository hidden_reason enum.
    repositories: { hidden_reason: [0, 1, 2] },
    # 'Client Specific' and NULL stay allowed on purpose: older proposals hold them. The form offers the other
    # three. approved and season are the integers of their enums.
    project_proposals: {
      project_type: ["General", "Spécifique au client / Client Specific", "N/A | S/O", "Client Specific"],
      approved: [0, 1],
      season: [0, 1, 2]
    },
    # The integers of the TeamMembership role enum (regular_member, lead, captain).
    team_memberships: { role: [0, 1, 2] },
    helps: { source: %w[help_page app] }
  }.freeze

  def up = add_value_checks(CHECKS)

  def down = remove_value_checks(CHECKS)
end
