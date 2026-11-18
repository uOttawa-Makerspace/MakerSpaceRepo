# frozen_string_literal: true

require Rails.root.join("lib/value_check_guard")

# Holds the membership status, user role and key columns to the values the app writes, with a database check on each
# (ValueCheckGuard: counts first and stops, changing nothing, if a row holds another value). No row is changed.
# `down` only drops the checks.
class AddValueChecksToMembershipAndAccessColumns < ActiveRecord::Migration[8.1]
  include ValueCheckGuard

  CHECKS = {
    memberships: { status: %w[pending paid failed expired revoked] },
    # NULL stays allowed on purpose: one older account has no role, and the model accepts a blank role.
    users: { role: ["regular_user", "admin", "staff", "volunteer", ""] },
    # The integers of the Key and KeyRequest enums.
    keys: { status: [0, 1, 2, 3, 4, 5], key_type: [0, 1, 2] },
    key_requests: { status: [0, 1, 2, 3], user_status: [0, 1, 2] }
  }.freeze

  def up = add_value_checks(CHECKS)

  def down = remove_value_checks(CHECKS)
end
