# frozen_string_literal: true

require "rails_helper"

# Chunk 13: VolunteerTaskJoinsController. It inherits only SessionsController:
# `create` needs sign-in plus staff or volunteer-program membership; `remove` needs sign-in plus owner or staff.
RSpec.describe "Volunteer task joins (HTTP contract)",
  type: :request,
  mutant_expression: "VolunteerTaskJoinsController*" do
  include FailingMailServer

  let(:task) { create(:volunteer_task, title: "open house", joins: 1) }
  let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }
  let(:other_volunteer) { create(:user, :volunteer_with_volunteer_program) }

  before { ActionMailer::Base.deliveries.clear }

  def join_params(user_id: nil, task_id: task.id)
    { volunteer_task_join: { volunteer_task_id: task_id, user_id: user_id }.compact }
  end

  def join!(params, headers: {})
    perform_enqueued_jobs { post volunteer_task_joins_path, params: params, headers: headers }
  end

  describe "POST /volunteer_task_joins (join)", mutant_expression: "VolunteerTaskJoinsController#create" do
    it "joins a volunteer, redirects back with a notice and sends two emails" do
      vol_login!(volunteer)
      expect { join!(join_params, headers: { "HTTP_REFERER" => volunteer_task_url(task) }) }
        .to change(VolunteerTaskJoin, :count).by(1)
      expect(response).to redirect_to(volunteer_task_url(task))
      expect(flash[:notice]).to eq("An user was successfully joined to this volunteer task.")
      row = VolunteerTaskJoin.last
      expect([row.user_id, row.volunteer_task_id, row.user_type, row.active]).to eq([volunteer.id, task.id, "Volunteer", true])

      expect(vol_deliveries.map { |m| [m.to, m.subject] }).to contain_exactly(
        [["volunteer@makerepo.com"], "New join in task: Open house"],
        [[volunteer.email], "New join in task: Open house"]
      )
    end

    it "shows the success page for a saved join when the mail server refuses the mails" do
      vol_login!(volunteer)
      expect do
        with_failing_mail_server { post volunteer_task_joins_path, params: join_params }
      end.to change(VolunteerTaskJoin, :count).by(1)
      expect(flash[:notice]).to eq("An user was successfully joined to this volunteer task.")
      perform_enqueued_jobs
      expect(vol_deliveries.map(&:to)).to contain_exactly(["volunteer@makerepo.com"], [volunteer.email])
    end

    it "notifies the last Staff/Admin joined to the task instead of the fallback address" do
      staff = create(:user, :staff)
      create(:volunteer_task_join, volunteer_task: task, user: staff, user_type: "Staff")
      vol_login!(volunteer)
      join!(join_params)
      expect(vol_deliveries.map(&:to)).to contain_exactly([staff.email], [volunteer.email])
    end

    it "falls back to the root path without a Referer" do
      vol_login!(volunteer)
      join!(join_params)
      expect(response).to redirect_to(root_path)
    end

    it "refuses a second volunteer once the task is full (counts active Volunteer joins)" do
      create(:volunteer_task_join, :active, volunteer_task: task)
      vol_login!(volunteer)
      expect { join!(join_params) }.not_to change(VolunteerTaskJoin, :count)
      expect(flash[:alert]).to eq("This task is already full")
      perform_enqueued_jobs
      expect(vol_deliveries).to be_empty
    end

    it "does not count ended joins toward capacity" do
      %i[completed left not_active].each { |trait| create(:volunteer_task_join, trait, volunteer_task: task) }
      vol_login!(volunteer)
      expect { join!(join_params) }.to change(VolunteerTaskJoin, :count).by(1)
    end

    it "does not count Staff/Admin joins toward capacity" do
      create(:volunteer_task_join, :active_not_volunteer, volunteer_task: task)
      vol_login!(volunteer)
      expect { join!(join_params) }.to change(VolunteerTaskJoin, :count).by(1)
    end

    it "refuses a second join of the same volunteer on a multi-seat task, with a message and no email" do
      big = create(:volunteer_task, joins: 3)
      vol_login!(volunteer)
      join!(join_params(task_id: big.id))
      ActionMailer::Base.deliveries.clear
      expect { join!(join_params(task_id: big.id)) }.not_to change(VolunteerTaskJoin, :count)
      expect(flash[:alert]).to eq("User is already on this task")
      perform_enqueued_jobs
      expect(vol_deliveries).to be_empty
    end

    it "gives the same refusal when the database catches a second join the validation missed" do
      big = create(:volunteer_task, joins: 3)
      create(:volunteer_task_join, volunteer_task: big, user: volunteer, state: "joined", user_type: "Volunteer")
      allow_any_instance_of(VolunteerTaskJoin).to receive(:valid?).and_return(true)
      vol_login!(volunteer)
      ActionMailer::Base.deliveries.clear
      expect { join!(join_params(task_id: big.id)) }.not_to change(VolunteerTaskJoin, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("User is already on this task")
      perform_enqueued_jobs
      expect(vol_deliveries).to be_empty
    end

    it "lets a volunteer who left the task join it again" do
      big = create(:volunteer_task, joins: 3)
      create(:volunteer_task_join, :left, volunteer_task: big, user: volunteer)
      vol_login!(volunteer)
      expect { join!(join_params(task_id: big.id)) }.to change(VolunteerTaskJoin, :count).by(1)
    end

    # capacity only counts user_type "Volunteer" (users.role), so a program member whose role is regular_user is stored as "Regular_user" and never consumes a seat
    it "stores a program member with role regular_user as Regular_user, leaving the seat free for others" do
      member = create(:user, :regular_user)
      Program.create!(user: member, program_type: Program::VOLUNTEER)
      vol_login!(member)
      expect { join!(join_params) }.to change(VolunteerTaskJoin, :count).by(1)
      expect(VolunteerTaskJoin.last.user_type).to eq("Regular_user")
      expect(task.volunteer_task_joins.active.user_type_volunteer.count).to eq(0)
      post login_authentication_path, params: { username_email: volunteer.username, password: VolunteerSpecHelpers::VOLUNTEER_PASSWORD }
      expect { join!(join_params) }.to change(VolunteerTaskJoin, :count).by(1)
      expect(task.volunteer_task_joins.count).to eq(2)
    end

    it "blocks that same member when the task is already full of Volunteer joins" do
      create(:volunteer_task_join, :active, volunteer_task: task)
      member = create(:user, :regular_user)
      Program.create!(user: member, program_type: Program::VOLUNTEER)
      vol_login!(member)
      expect { join!(join_params) }.not_to change(VolunteerTaskJoin, :count)
      expect(flash[:alert]).to eq("This task is already full")
    end

    it "refuses a regular user with no volunteer program" do
      vol_login!(create(:user, :regular_user))
      expect { join!(join_params) }.not_to change(VolunteerTaskJoin, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You cannot access this area.")
      perform_enqueued_jobs
      expect(vol_deliveries).to be_empty
    end

    it "ignores a user_id param from a non-staff user" do
      vol_login!(volunteer)
      join!(join_params(user_id: other_volunteer.id))
      expect(VolunteerTaskJoin.last.user_id).to eq(volunteer.id)
    end

    it "lets staff join another user, regardless of capacity" do
      create(:volunteer_task_join, :active, volunteer_task: task)
      staff = create(:user, :staff)
      vol_login!(staff)
      expect { join!(join_params(user_id: volunteer.id)) }.to change(VolunteerTaskJoin, :count).by(1)
      expect(VolunteerTaskJoin.last.user_id).to eq(volunteer.id.to_s.to_i)
      expect(VolunteerTaskJoin.last.user_type).to eq("Volunteer")
    end

    it "joins staff to themselves when no user_id is given, typed Staff" do
      staff = create(:user, :staff)
      vol_login!(staff)
      join!(join_params)
      expect(VolunteerTaskJoin.last.attributes.values_at("user_id", "user_type")).to eq([staff.id, "Staff"])
    end

    it "refuses a user with no role with a message and creates nothing, whether the role is blank or missing" do
      staff = create(:user, :staff)
      roleless = create(:user, :regular_user)
      vol_login!(staff)
      ["", nil].each do |role|
        roleless.update_column(:role, role)
        expect { join!(join_params(user_id: roleless.id)) }.not_to change(VolunteerTaskJoin, :count)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("User type cannot be set: the user has no role")
      end
    end

    it "500s when staff names a nonexistent user" do
      vol_login!(create(:user, :staff))
      expect { join!(join_params(user_id: 999_999)) }.not_to change(VolunteerTaskJoin, :count)
      expect(response).to have_http_status(:internal_server_error)
    end

    it "500s for a nonexistent task" do
      vol_login!(volunteer)
      join!(join_params(task_id: 999_999))
      expect(response).to have_http_status(:internal_server_error)
    end

    it "redirects to root with the missing-param message when the key is absent" do
      vol_login!(volunteer)
      post volunteer_task_joins_path, params: {}
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to match(/The form is missing required information/)
    end

    it "redirects a guest to login, nothing persisted" do
      expect { join!(join_params) }.not_to change(VolunteerTaskJoin, :count)
      expect(response).to redirect_to(login_path)
      perform_enqueued_jobs
      expect(vol_deliveries).to be_empty
    end

    it "redirects a guest to login even when the task is full" do
      create(:volunteer_task_join, :active, volunteer_task: task)
      join!(join_params)
      expect(response).to redirect_to(login_path)
    end
  end

  describe "notification recipient", mutant_expression: "VolunteerTaskJoinsController#create" do
    it "ignores staff whose join was removed" do
      gone = create(:user, :staff)
      current = create(:user, :staff)
      create(:volunteer_task_join, volunteer_task: task, user: current, user_type: "Staff")
      create(:volunteer_task_join, :not_active, volunteer_task: task, user: gone, user_type: "Staff")
      vol_login!(volunteer)
      join!(join_params)
      expect(vol_deliveries.map(&:to)).to contain_exactly([current.email], [volunteer.email])
    end
  end

  describe "POST /volunteer_task_joins/remove", mutant_expression: "VolunteerTaskJoinsController#remove" do
    let!(:join) { create(:volunteer_task_join, :active, volunteer_task: task, user: volunteer) }
    let(:remove_params) { { volunteer_task_join: { user_id: volunteer.id, volunteer_task_id: task.id } } }

    it "lets the volunteer leave: marks the join left, notice, redirect back, no email" do
      vol_login!(volunteer)
      expect do
        perform_enqueued_jobs { post remove_volunteer_task_joins_path, params: remove_params, headers: { "HTTP_REFERER" => volunteer_task_url(task) } }
      end.not_to change(VolunteerTaskJoin, :count)
      expect(join.reload).to have_attributes(active: false, state: "left", state_changed_by_id: volunteer.id)
      expect(join.state_changed_at).to be_within(1.minute).of(Time.current)
      expect(response).to redirect_to(volunteer_task_url(task))
      expect(flash[:notice]).to eq("User was removed from the Volunteer Task")
      perform_enqueued_jobs
      expect(vol_deliveries).to be_empty
    end

    it "frees the seat for another volunteer" do
      vol_login!(volunteer)
      post remove_volunteer_task_joins_path, params: remove_params
      vol_login!(other_volunteer)
      post volunteer_task_joins_path, params: join_params
      expect(task.volunteer_task_joins.joined.pluck(:user_id)).to eq([other_volunteer.id])
      expect(task.volunteer_task_joins.pluck(:user_id)).to contain_exactly(volunteer.id, other_volunteer.id)
    end

    # remove needs sign-in, and the target must be the caller or the caller must be staff
    it "refuses another volunteer removing someone else" do
      vol_login!(other_volunteer)
      expect { post remove_volunteer_task_joins_path, params: remove_params }.not_to change(VolunteerTaskJoin, :count)
      expect(flash[:alert]).to eq("You are not authorized to remove this user from the task.")
    end

    it "refuses a regular user removing someone else" do
      vol_login!(create(:user, :regular_user))
      expect { post remove_volunteer_task_joins_path, params: remove_params }.not_to change(VolunteerTaskJoin, :count)
    end

    it "redirects a guest to login and removes nothing" do
      expect { post remove_volunteer_task_joins_path, params: remove_params }.not_to change(VolunteerTaskJoin, :count)
      expect(response).to redirect_to(login_path)
    end

    it "lets staff remove anyone, recording who removed them" do
      staff = create(:user, :staff)
      vol_login!(staff)
      expect { post remove_volunteer_task_joins_path, params: remove_params }.to change { join.reload.active }.to(false)
      expect(join).to have_attributes(state: "removed", state_changed_by_id: staff.id)
      expect(flash[:notice]).to eq("User was removed from the Volunteer Task")
    end

    it "lets an admin remove anyone" do
      vol_login!(create(:user, :admin))
      expect { post remove_volunteer_task_joins_path, params: remove_params }.to change { join.reload.active }.to(false)
    end

    it "ends the joined row of the user and leaves other rows alone" do
      old = create(:volunteer_task_join, :completed, volunteer_task: task, user: volunteer)
      other = create(:volunteer_task_join, :active, volunteer_task: task, user: other_volunteer)
      vol_login!(volunteer)
      expect { post remove_volunteer_task_joins_path, params: remove_params }.not_to change(VolunteerTaskJoin, :count)
      expect([join, old, other].map { |j| j.reload.state }).to eq(%w[left completed joined])
    end

    it "refuses a user with no joined row and changes nothing" do
      join.finish!(:completed, by: volunteer)
      vol_login!(volunteer)
      expect { post remove_volunteer_task_joins_path, params: remove_params }.not_to change { join.reload.updated_at }
      expect(flash[:alert]).to eq("The user to remove is not on this task.")
      expect(flash[:notice]).to be_nil
    end

    it "refuses removing the creator when nobody else is joined, and hands the task over once someone is" do
      creator = create(:user, :staff)
      task.update!(user: creator)
      join.finish!(:left, by: volunteer)
      creator_join = create(:volunteer_task_join, :active_not_volunteer, volunteer_task: task, user: creator)
      vol_login!(creator)
      params = { volunteer_task_join: { user_id: creator.id, volunteer_task_id: task.id } }
      post remove_volunteer_task_joins_path, params: params
      expect(flash[:alert]).to eq("There must be at least one staff member assigned to this task.")
      expect([creator_join.reload.active, task.reload.user_id]).to eq([true, creator.id])

      join.update!(active: true, state: "joined")
      post remove_volunteer_task_joins_path, params: params
      expect([creator_join.reload.active, task.reload.user_id]).to eq([false, volunteer.id])
    end

    it "redirects with the missing-param alert instead of a 500 when the volunteer_task_join param is missing" do
      vol_login!(volunteer)
      expect { post remove_volunteer_task_joins_path }.not_to change(VolunteerTaskJoin, :count)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to include("volunteer_task_join")
    end

    it "redirects with the missing-param alert when volunteer_task_join is a plain string" do
      vol_login!(volunteer)
      expect { post remove_volunteer_task_joins_path, params: { volunteer_task_join: "x" } }
        .not_to change(VolunteerTaskJoin, :count)
      expect(response).to redirect_to(root_path)
    end

    it "refuses a user who never joined the task, with a message" do
      vol_login!(other_volunteer)
      post remove_volunteer_task_joins_path,
           params: { volunteer_task_join: { user_id: other_volunteer.id, volunteer_task_id: task.id } }
      expect(flash[:alert]).to eq("The user to remove is not on this task.")
    end

    it "404s when the task does not exist" do
      vol_login!(other_volunteer)
      post remove_volunteer_task_joins_path,
           params: { volunteer_task_join: { user_id: other_volunteer.id, volunteer_task_id: 999_999 } }
      expect(response).to have_http_status(:not_found)
    end
  end
end
