# frozen_string_literal: true

require "rails_helper"

# Locking and unlocking an account from its profile page.
RSpec.describe "Admin lock toggle (PUT /admin/users/toggle_lock_user)", type: :request do
  let(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :regular_user) }

  before do
    block_external_http!
    post login_authentication_path, params: { username_email: admin.username, password: "asa32A353#" }
  end

  it "locks an unlocked account, then unlocks it" do
    put toggle_lock_user_admin_users_path, params: { id: member.id }
    expect(member.reload.locked).to be(true)
    expect(flash[:notice]).to eq(I18n.t("admin_area.users.flash.locked"))

    put toggle_lock_user_admin_users_path, params: { id: member.id }
    expect(member.reload.locked).to be(false)
    expect(flash[:notice]).to eq(I18n.t("admin_area.users.flash.unlocked"))
  end

  it "refuses to lock the last usable admin and changes nothing" do
    put toggle_lock_user_admin_users_path, params: { id: admin.id }
    expect(flash[:alert]).to eq(User::LAST_ADMIN_LOCK_MESSAGE)
    expect(admin.reload.locked).not_to be(true)
  end
end
