# frozen_string_literal: true

require "rails_helper"
require Rails.root.join(
  "db/migrate/20261118160000_add_value_checks_to_proposal_session_track_announcement_and_repository_columns"
)

RSpec.describe AddValueChecksToProposalSessionTrackAnnouncementAndRepositoryColumns do
  it_behaves_like "a migration adding value checks",
                  rows: {
                    project_proposals: -> { create(:project_proposal) },
                    training_sessions: -> { create(:training_session) },
                    learning_module_tracks: -> { create(:learning_module_track) },
                    announcements: -> { create(:announcement, :all) },
                    repositories: -> { create(:repository) }
                  },
                  legacy: {
                    %i[project_proposals client_type] => [nil],
                    %i[training_sessions level] => [nil],
                    %i[learning_module_tracks status] => [nil],
                    %i[announcements public_goal] => [nil],
                    %i[repositories share_type] => [nil]
                  }
end
