# frozen_string_literal: true

require "rails_helper"

# Who holds which role and space, and what keeps one usable admin: the class and instance writers on User.
# The history rows are read through AdminChange, the record of who did what.
module UserRoleChangeHelpers
  def history_of(user)
    AdminChange.where(subject_id: user.id).order(:id).pluck(:action, :actor_id)
  end

  # Records which users' connections were closed; the websocket server is outside the database.
  def record_disconnects(disconnected)
    allow(ActionCable.server.remote_connections).to receive(:where) do |current_user:|
      double("remote").tap { |remote| allow(remote).to receive(:disconnect) { disconnected << current_user } }
    end
  end
end

RSpec.describe User, ".change_roles!", type: :model do
  include UserRoleChangeHelpers

  let!(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :regular_user) }

  it "takes ids as the form sends them, text with a blank entry, and records the admin" do
    User.change_roles!(["", member.id.to_s], "staff", by: admin)

    expect(member.reload.role).to eq("staff")
    expect(history_of(member)).to eq([["role_changed", admin.id]])
  end

  it "takes a single id that is not in a list" do
    User.change_roles!(member.id, "volunteer", by: admin)

    expect(member.reload.role).to eq("volunteer")
  end

  it "does not refuse to set the only admin to admin" do
    expect { User.change_roles!([admin.id], "admin", by: admin) }.not_to raise_error

    expect(admin.reload.role).to eq("admin")
  end

  it "refuses to demote the only usable admin, with the last-admin message" do
    expect { User.change_roles!([admin.id], "staff", by: admin) }
      .to raise_error(User::LastAdminError, "You cannot remove the last admin.")

    expect(admin.reload.role).to eq("admin")
  end

  it "changes a user who is not an admin even when no admin can sign in" do
    User.where(id: admin.id).update_all(deactivated_at: Time.current)

    User.change_roles!([member.id], "staff")

    expect(member.reload.role).to eq("staff")
  end
end

RSpec.describe User, ".change_roles_and_spaces!", type: :model do
  include UserRoleChangeHelpers

  let!(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }
  let(:space) { create(:space) }

  it "changes only the roles when no spaces are given" do
    StaffSpace.create!(user: staff, space: space)

    User.change_roles_and_spaces!([member.id], "staff", nil, by: admin)

    expect(member.reload.role).to eq("staff")
    expect(staff.staff_spaces.pluck(:space_id)).to eq([space.id])
  end

  it "changes only the spaces when no role is given" do
    User.change_roles_and_spaces!([member.id], nil, { staff.id => [space.id] }, by: admin)

    expect(member.reload.role).to eq("regular_user")
    expect(staff.staff_spaces.pluck(:space_id)).to eq([space.id])
  end

  it "records the admin on both the role change and the space change" do
    User.change_roles_and_spaces!([member.id], "volunteer", { staff.id => [space.id] }, by: admin)

    expect(history_of(member)).to eq([["role_changed", admin.id]])
    expect(history_of(staff)).to eq([["spaces_changed", admin.id]])
  end
end

RSpec.describe User, ".promote_to_staff!", type: :model do
  include UserRoleChangeHelpers

  let!(:admin) { create(:user, :admin) }

  it "promotes a user with no role and a volunteer, leaving admins and staff as they are" do
    nobody = create(:user, :regular_user)
    nobody.update_columns(role: nil)
    volunteer = create(:user, :volunteer)
    staff = create(:user, :staff)

    User.promote_to_staff!([nobody.id, volunteer.id, staff.id, admin.id], by: admin)

    expect([nobody, volunteer, staff, admin].map { |user| user.reload.role }).to eq(%w[staff staff staff admin])
    expect(history_of(volunteer)).to eq([["role_changed", admin.id]])
    expect(history_of(staff) + history_of(admin)).to be_empty
  end

  it "promotes only the users listed" do
    listed = create(:user, :regular_user)
    bystander = create(:user, :regular_user)

    User.promote_to_staff!([listed.id], by: admin)

    expect([listed.reload.role, bystander.reload.role]).to eq(%w[staff regular_user])
  end

  it "takes a single id that is not in a list" do
    member = create(:user, :regular_user)

    User.promote_to_staff!(member.id)

    expect(member.reload.role).to eq("staff")
  end
end

RSpec.describe User, ".promote_and_add_spaces!", type: :model do
  include UserRoleChangeHelpers

  let!(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :regular_user) }
  let(:space) { create(:space) }

  it "takes a single username and space ids as text with a blank entry, and records the admin" do
    User.promote_and_add_spaces!(member.username, ["", space.id.to_s], by: admin)

    expect(member.reload.role).to eq("staff")
    expect(member.staff_spaces.pluck(:space_id)).to eq([space.id])
    expect(history_of(member)).to eq([["role_changed", admin.id], ["spaces_changed", admin.id]])
  end
end

RSpec.describe User, ".guarding_last_admin!", type: :model do
  it "runs a change to someone who is not an admin even when no admin can sign in" do
    admin = create(:user, :admin)
    member = create(:user, :regular_user)
    User.where(id: admin.id).update_all(deactivated_at: Time.current)

    expect(User.guarding_last_admin!([member.id]) { :ran }).to eq(:ran)
  end
end

RSpec.describe User, "#change_role!", type: :model do
  include UserRoleChangeHelpers

  let!(:admin) { create(:user, :admin) }
  let(:disconnected) { [] }

  before { record_disconnects(disconnected) }

  it "refuses a role that does not exist, naming it" do
    staff = create(:user, :staff)

    expect { staff.change_role!("root") }.to raise_error(ArgumentError, 'unknown role "root"')

    expect(staff.reload.role).to eq("staff")
  end

  it "stores the new role, records the change with the admin and returns the user" do
    member = create(:user, :regular_user)

    expect(member.change_role!("staff", by: admin)).to be(member)

    expect(User.find(member.id).role).to eq("staff")
    expect(AdminChange.where(subject_id: member.id).pluck(:actor_id, :details))
      .to eq([[admin.id, { "from" => "regular_user", "to" => "staff" }]])
  end

  it "records nothing when the user already has the role" do
    member = create(:user, :regular_user)

    member.change_role!("regular_user", by: admin)

    expect(history_of(member)).to be_empty
  end

  it "keeps the old role when the history row cannot be written" do
    member = create(:user, :regular_user)
    removed_actor = create(:user, :admin)
    User.unscoped.where(id: removed_actor.id).delete_all

    expect { member.change_role!("staff", by: removed_actor) }.to raise_error(ActiveRecord::InvalidForeignKey)

    expect(User.find(member.id).role).to eq("regular_user")
  end

  it "changes the role of an account whose stored record no longer passes validation" do
    member = create(:user, :regular_user)
    member.update_columns(gender: "stale value")

    member.reload.change_role!("volunteer")

    expect(User.find(member.id).role).to eq("volunteer")
  end

  it "closes the connections of an admin who is demoted, and none on a promotion" do
    staff = create(:user, :staff)
    member = create(:user, :regular_user)

    member.change_role!("staff")
    staff.change_role!("admin")
    staff.change_role!("regular_user")

    expect(disconnected).to eq([staff])
  end

  it "closes no connection when a user below staff changes role" do
    create(:user, :regular_user).change_role!("volunteer")

    expect(disconnected).to be_empty
  end
end

RSpec.describe User, "#deactivatable_by?", type: :model do
  let(:admin) { create(:user, :admin) }

  it "lets an admin deactivate another account" do
    expect(create(:user, :regular_user).deactivatable_by?(admin)).to be(true)
  end

  it "does not let an admin deactivate their own account, even through another copy of it" do
    expect(admin.deactivatable_by?(User.find(admin.id))).to be(false)
  end

  it "does not let a staff member deactivate anyone" do
    expect(create(:user, :regular_user).deactivatable_by?(create(:user, :staff))).to be(false)
  end
end

RSpec.describe User, "#deactivated?", type: :model do
  it "is false for an account that was never deactivated and true once it is" do
    user = create(:user, :regular_user)
    before_deactivation = user.deactivated?

    user.deactivate!

    expect([before_deactivation, User.find(user.id).deactivated?]).to eq([false, true])
  end
end

RSpec.describe User, "#disconnect_cable!", type: :model do
  include UserRoleChangeHelpers

  it "closes the connections of this user only" do
    disconnected = []
    record_disconnects(disconnected)
    user = create(:user, :regular_user)

    user.disconnect_cable!

    expect(disconnected).to eq([user])
  end
end

RSpec.describe User, "#change_deactivation!", type: :model do
  include ActiveSupport::Testing::TimeHelpers

  # Created first, so it is the row an unscoped read without the id would be likely to return.
  let!(:bystander) { create(:user, :regular_user) }
  let(:user) { create(:user, :regular_user) }
  let(:moment) { Time.zone.local(2026, 3, 10, 12, 0, 0) }

  it "stamps deactivated_at and updated_at with the same instant and keeps the instance in step with the row" do
    user

    travel_to(moment) { user.deactivate! }

    row = User.find(user.id)
    expect([row.deactivated_at, row.updated_at]).to eq([moment, moment])
    expect([user.deactivated_at, user.updated_at, user.token_version]).to eq([moment, moment, row.token_version])
  end

  it "stamps both columns with one reading of a running clock" do
    user
    reads = 0
    allow(Time).to(receive(:now).and_wrap_original { |clock| clock.call + (reads += 1) })

    user.deactivate!

    row = User.find(user.id)
    expect(row.updated_at).to eq(row.deactivated_at)
  end

  it "reads back this account's own row when there is nothing to change" do
    bystander.update_columns(token_version: 40)
    user.deactivate!
    stale = User.find(user.id)
    User.where(id: user.id).update_all("token_version = 7")

    expect(stale.deactivate!).to be(false)

    expect(stale.token_version).to eq(7)
  end

  it "answers false, not an error, for a deleted account that is already in the state asked for" do
    user.deactivate!
    user.soft_delete!

    expect(user.deactivate!).to be(false)
    expect(User.unscoped.find(user.id).deactivated_at).to be_present
  end

  it "says which account is gone when the row no longer exists" do
    id = user.id
    User.unscoped.where(id: id).delete_all

    expect { user.reactivate! }.to raise_error(ActiveRecord::RecordNotFound, "User #{id} no longer exists")
  end
end

RSpec.describe User, "#raise_missing_row!", type: :model do
  it "says which account is gone when an admin lock finds no row" do
    user = create(:user, :regular_user)
    id = user.id
    User.unscoped.where(id: id).delete_all

    expect { user.admin_lock! }.to raise_error(ActiveRecord::RecordNotFound, "User #{id} no longer exists")
  end
end

RSpec.describe User, "#restore!", type: :model do
  it "brings back a deleted account that no longer passes validation and returns it" do
    user = create(:user, :regular_user)
    user.soft_delete!
    user.update_columns(gender: "stale value")

    expect(user.restore!).to be(user)

    expect(User.unscoped.find(user.id).deleted).to be(false)
  end
end

RSpec.describe User, ".delete_account!", type: :model do
  include ActiveSupport::Testing::TimeHelpers

  include UserRoleChangeHelpers

  let!(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :regular_user) }

  it "hides the account, records the admin and answers true" do
    expect(User.delete_account!(member, by: admin)).to be(true)

    expect(User.unscoped.find(member.id).deleted).to be(true)
    expect(history_of(member)).to eq([["account_deleted", admin.id]])
  end

  it "answers false and records nothing more for an account already deleted" do
    User.delete_account!(member, by: admin)

    expect(User.delete_account!(User.unscoped.find(member.id), by: admin)).to be(false)

    expect(history_of(member)).to eq([["account_deleted", admin.id]])
  end

  it "ends this user's open visit at the time of deletion and leaves finished and other visits alone" do
    moment = Time.zone.local(2026, 3, 10, 12, 0, 0)
    space = create(:space)
    open_visit = create(:lab_session, user: member, space: space, sign_in_time: moment - 2.hours,
                                      sign_out_time: moment + 6.hours)
    finished = create(:lab_session, user: member, space: space, sign_in_time: moment - 3.days,
                                    sign_out_time: moment - 2.days)
    other = create(:lab_session, user: admin, space: space, sign_in_time: moment - 2.hours,
                                 sign_out_time: moment + 6.hours)

    travel_to(moment) { User.delete_account!(member, by: admin) }

    expect([open_visit, finished, other].map { |visit| visit.reload.sign_out_time })
      .to eq([moment, moment - 2.days, moment + 6.hours])
  end

  it "refuses someone who is not an admin" do
    staff = create(:user, :staff)

    expect { User.delete_account!(member, by: staff) }.to raise_error(User::NotAdminError)

    expect(member.reload.deleted).to be(false)
  end

  it "refuses to delete the only usable admin" do
    expect { User.delete_account!(admin, by: admin) }.to raise_error(User::LastAdminError)

    expect(admin.reload.deleted).to be(false)
  end
end

RSpec.describe User, ".restore_account!", type: :model do
  include UserRoleChangeHelpers

  let!(:admin) { create(:user, :admin) }
  let(:member) { create(:user, :regular_user) }

  it "brings back the account and the repository its deletion hid, recording the admin" do
    repository = create(:repository, owner: member, user_id: member.id)
    User.delete_account!(member, by: admin)

    expect(User.restore_account!(User.unscoped.find(member.id), by: admin)).to be(true)

    expect(User.find(member.id).deleted).to be(false)
    expect(Repository.unscoped.find(repository.id)).to have_attributes(deleted: false, hidden_reason: nil)
    expect(history_of(member)).to eq([["account_deleted", admin.id], ["account_restored", admin.id]])
  end

  it "answers false to a second restore made from a copy loaded while the account was deleted" do
    User.delete_account!(member, by: admin)
    stale = User.unscoped.find(member.id)
    User.restore_account!(User.unscoped.find(member.id), by: admin)

    expect(User.restore_account!(stale, by: admin)).to be(false)

    expect(history_of(member)).to eq([["account_deleted", admin.id], ["account_restored", admin.id]])
  end

  it "answers false and records nothing for an account that is not deleted" do
    expect(User.restore_account!(member, by: admin)).to be(false)

    expect(history_of(member)).to be_empty
  end
end
