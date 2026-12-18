# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261117200100_add_value_checks_to_locker_and_order_columns")

RSpec.describe AddValueChecksToLockerAndOrderColumns do
  it_behaves_like "a migration adding value checks",
                  rows: {
                    locker_rentals: -> { create(:locker_rental, :active) },
                    lockers: -> { create(:locker) },
                    order_items: -> { create(:order_item) },
                    job_order_statuses: lambda {
                      create(:job_order_status, job_order: create(:job_order), job_status: create(:job_status),
                                                user: create(:user))
                    },
                    job_service_groups: -> { create(:job_service_group) }
                  },
                  legacy: { %i[locker_rentals requested_as] => [nil], %i[job_order_statuses reason] => [nil] }
end
