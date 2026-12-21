# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117200000_add_value_checks_to_membership_and_access_columns")

RSpec.describe AddValueChecksToMembershipAndAccessColumns do
  it_behaves_like "a migration adding value checks",
                  rows: {
                    memberships: -> { create(:membership) },
                    users: -> { create(:user) },
                    keys: -> { create(:key, space: create(:space)) },
                    key_requests: lambda {
                      create(:key_request, :all_questions_answered, user: create(:user), supervisor: create(:user),
                                                                    space: create(:space))
                    }
                  },
                  legacy: { %i[users role] => [nil, ""] }
end
