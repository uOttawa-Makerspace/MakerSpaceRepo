# frozen_string_literal: true

require "rails_helper"

# Each admin page that changes a member's account records the change with the signed-in admin as the actor.
RSpec.describe "Recording admin changes from the admin pages", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:admin) { create(:user, :admin) }
  let!(:member) { create(:user, :regular_user, booking_approval: false) }

  around { |example| travel_to(Time.zone.local(2026, 11, 10, 14, 30)) { example.run } }

  before do
    block_external_http!
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
  end

  def recorded = AdminChange.order(:id).pluck(:subject_id, :actor_id, :action)

  it "records a role change" do
    patch set_role_admin_users_path, params: { role: "staff", user_ids: [member.id] }
    expect(recorded).to eq([[member.id, admin.id, "role_changed"]])
  end

  it "records a promotion with its spaces from the staff spaces form" do
    space = create(:space)
    post bulk_add_users_staff_spaces_path, params: { space_ids: [space.id], user_ids: [member.username] }
    expect(recorded).to eq([[member.id, admin.id, "role_changed"], [member.id, admin.id, "spaces_changed"]])
  end

  it "records a deactivation and a reactivation" do
    delete admin_user_activation_path(member)
    post admin_user_activation_path(member)
    expect(recorded).to eq([[member.id, admin.id, "account_deactivated"], [member.id, admin.id, "account_reactivated"]])
  end

  it "records a lock and an unlock" do
    2.times { put toggle_lock_user_admin_users_path, params: { id: member.id } }
    expect(recorded).to eq([[member.id, admin.id, "account_locked"], [member.id, admin.id, "account_unlocked"]])
  end

  it "records a restore of a deleted account" do
    User.delete_account!(member, actor: admin)
    patch restore_user_admin_users_path, params: { id: member.id }
    expect(recorded).to eq([[member.id, admin.id, "account_deleted"], [member.id, admin.id, "account_restored"]])
  end

  it "records a custom membership grant and its revoke" do
    create(:membership_tier, title_en: "Custom Membership", duration: 1)
    post admin_create_membership_memberships_path, params: { user_id: member.id, extend_days: 5 }
    patch revoke_membership_path(member.memberships.sole)
    expect(recorded).to eq([[member.id, admin.id, "membership_granted"], [member.id, admin.id, "membership_revoked"]])
  end

  it "records booking access granted and then revoked" do
    put approve_access_sub_space_booking_index_path, params: { user_id: member.id }
    put deny_access_sub_space_booking_index_path, params: { id: member.user_booking_approvals.sole.id }
    expect(recorded).to eq([[member.id, admin.id, "booking_access_approved"],
                            [member.id, admin.id, "booking_access_revoked"]])
  end

  it "records a certification demotion" do
    certification = create(:certification, user: member)
    patch admin_certification_path(certification),
          params: { certification: { active: false, demotion_reason: "Unsafe" } }
    expect(recorded).to eq([[member.id, admin.id, "certification_demoted"]])
  end
end
