# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117200400_add_value_checks_to_project_and_help_columns")

RSpec.describe AddValueChecksToProjectAndHelpColumns do
  # The test database has the later, narrower project type check (20261118110000 relabeled 'Client Specific'), so
  # each example first puts this migration's own check back.
  before do
    conn = ActiveRecord::Base.connection
    conn.remove_check_constraint(:project_proposals, name: "project_proposals_project_type_check")
    ActiveRecord::Migration.suppress_messages { described_class.new.migrate(:up) }
  end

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
