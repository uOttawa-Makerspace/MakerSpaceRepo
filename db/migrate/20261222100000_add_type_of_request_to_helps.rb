# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# Keeps the help form's "Type of request" with the request: one nullable column with no default and no backfill,
# held to the values the form posts by a database check. Requests saved before keep NULL; no row is changed.
class AddTypeOfRequestToHelps < ActiveRecord::Migration[8.1]
  include ValueCheckGuard

  # Raised by #down while a request has a type: dropping the column would lose it.
  class RequestTypesRecorded < StandardError; end

  CHECKS = {
    helps: { type_of_request: ["General question", "Technical issue", "Feature request", "Other"] }
  }.freeze

  def up
    execute "SET LOCAL lock_timeout = '5s'"
    add_column :helps, :type_of_request, :string
    add_value_checks(CHECKS)
  end

  # Refuses while any request has a type; otherwise drops the new column, and its check with it.
  def down
    execute "SET LOCAL lock_timeout = '5s'"
    execute "LOCK TABLE helps IN ACCESS EXCLUSIVE MODE"
    recorded = select_value("SELECT COUNT(type_of_request) FROM helps").to_i
    if recorded.positive?
      raise RequestTypesRecorded,
            "helps holds #{recorded} rows with a type of request; export them before rolling back, " \
            "nothing was changed"
    end

    remove_column :helps, :type_of_request
  end
end
