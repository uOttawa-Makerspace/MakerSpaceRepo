# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117200400_add_value_checks_to_project_and_help_columns")

RSpec.describe AddValueChecksToProjectAndHelpColumns do
  it_behaves_like "a migration adding value checks",
                  rows: {
                    # A hidden reason is only stored on a hidden repository.
                    repositories: -> { create(:repository, deleted: true) },
                    project_proposals: -> { create(:project_proposal) },
                    team_memberships: lambda {
                      TeamMembership.create!(team: Team.create!(name: "Checks"), user: create(:user))
                    },
                    helps: lambda {
                      Help.create!(name: "Pat", email: "pat@example.test", subject: "A long enough subject",
                                   comments: "Something broke", source: Help::APP)
                    }
                  },
                  legacy: { %i[project_proposals project_type] => ["Client Specific", nil] }
end
