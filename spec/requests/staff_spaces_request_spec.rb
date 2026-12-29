# frozen_string_literal: true

require "rails_helper"

# StaffSpacesController#bulk_add_users (StaffAreaController: staff or admin).
# Guests go to /login?back_to=…; regular users to root with an alert.

RSpec.describe "StaffSpaces",
  type: :request,
  mutant_expression: ["StaffSpacesController*", "StaffSpacesController#bulk_add_users",
                      "User.promote_and_add_spaces!", "User.promote_to_staff!"] do
  include SpacesSpecHelpers

  let!(:space_a) { create(:space) }
  let!(:space_b) { create(:space) }
  let!(:target) { create(:user, :regular_user) }
  let(:params) { { space_ids: [space_a.id, space_b.id], user_ids: [target.username] } }

  def state = [StaffSpace.count, target.reload.role]

  describe "auth" do
    it "sends a guest to login with back_to" do
      expect { post bulk_add_users_staff_spaces_path, params: params }.not_to(change { state })
      expect(response).to redirect_to(login_path)
    end

    it "sends a regular user to root with an alert" do
      sign_in_as(:regular)
      expect { post bulk_add_users_staff_spaces_path, params: params }.not_to(change { state })
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
    end
  end

  %i[admin].each do |role|
    context "as #{role}" do
      before { sign_in_as(role) }

      it "promotes the users to staff and gives each a StaffSpace per space with distinct palette colours" do
        expect { post bulk_add_users_staff_spaces_path, params: params }.to change(StaffSpace, :count).by(2)
        expect(response).to redirect_to(root_path)
        expect(flash[:notice]).to eq("Successfully added users to spaces.")
        expect(target.reload.role).to eq("staff")
        expect(StaffSpace.where(user: target).pluck(:space_id)).to match_array([space_a.id, space_b.id])
        expect(StaffSpace.where(user: target).pluck(:color)).to all(eq("#e6194b")) # first free colour per space
      end

      it "leaves an admin in the list as an admin without an error" do
        other = create(:user, :admin)
        post bulk_add_users_staff_spaces_path, params: params.merge(user_ids: [other.username, target.username])
        expect(response).to redirect_to(root_path)
        expect(other.reload.role).to eq("admin")
        expect(target.reload.role).to eq("staff")
      end

      it "promotes a user whose stored record no longer passes validation" do
        target.update_column(:name, "Pat <b>Target</b>") # older rows predate the name format check
        post bulk_add_users_staff_spaces_path, params: params
        expect(target.reload.role).to eq("staff")
      end

      it "is idempotent and skips unknown usernames" do
        post bulk_add_users_staff_spaces_path, params: params.merge(user_ids: [target.username, "nobody"])
        expect { post bulk_add_users_staff_spaces_path, params: params }.not_to change(StaffSpace, :count)
        expect(StaffSpace.count).to eq(2)
      end

      it "does not demote an admin target" do
        other = create(:user, :admin)
        post bulk_add_users_staff_spaces_path, params: { space_ids: [space_a.id], user_ids: [other.username] }
        expect(other.reload.role).to eq("admin") # staff? is true for admins, so the role update is skipped
      end

      it "promotes several users and adds the spaces to each, keeping the spaces they already have" do
        other = create(:user, :regular_user)
        space_c = create(:space)
        StaffSpace.create!(user: target, space: space_c)
        post bulk_add_users_staff_spaces_path, params: params.merge(user_ids: [target.username, other.username])
        expect([target, other].map { |user| user.reload.role }).to eq(%w[staff staff])
        expect(StaffSpace.where(user: target).pluck(:space_id)).to match_array([space_a.id, space_b.id, space_c.id])
        expect(StaffSpace.where(user: other).pluck(:space_id)).to match_array([space_a.id, space_b.id])
      end

      it "changes nobody when a chosen space does not exist, and names the first user by id" do
        other = create(:user, :regular_user)
        target.update!(name: "Pat Target") # rewrites the row, so it no longer comes first in an unordered read
        missing_space = Space.maximum(:id) + 1000
        bad_params = params.merge(user_ids: [other.username, target.username], space_ids: [space_a.id, missing_space])
        expect { post bulk_add_users_staff_spaces_path, params: bad_params }
          .not_to(change { state + [other.reload.role] })
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("admin_area.users.flash.spaces_not_changed", name: target.name))
        expect(flash[:notice]).to be_nil
      end

      it "ignores the blank entry the form sends for the user select and a blank space value" do
        form_params = { user_ids: ["", target.username], space_ids: ["", space_a.id.to_s] }
        post bulk_add_users_staff_spaces_path, params: form_params
        expect(flash[:alert]).to be_nil
        expect(flash[:notice]).to eq("Successfully added users to spaces.")
        expect(target.reload.role).to eq("staff")
        expect(StaffSpace.where(user: target).pluck(:space_id)).to eq([space_a.id])
      end

      it "alerts when spaces or users are missing" do
        post bulk_add_users_staff_spaces_path, params: { space_ids: [space_a.id] }
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("Make sure you selected spaces and users.")
        post bulk_add_users_staff_spaces_path, params: { user_ids: [target.username] }
        expect(flash[:alert]).to eq("Make sure you selected spaces and users.")
        expect(StaffSpace.count).to eq(0)
      end

      it "redirects back to the referer" do
        post bulk_add_users_staff_spaces_path, params: params, headers: { "HTTP_REFERER" => admin_spaces_url }
        expect(response).to redirect_to(admin_spaces_url)
      end
    end
  end

  # only admins may promote users to staff / attach them to spaces
  it "refuses a plain staff user (no promotion, no StaffSpace)" do
    sign_in_as(:staff)
    expect { post bulk_add_users_staff_spaces_path, params: params }.not_to(change { state })
    expect(response).to redirect_to(root_path)
    expect(flash[:alert]).to eq("You don't have access to that page.")
  end
end
