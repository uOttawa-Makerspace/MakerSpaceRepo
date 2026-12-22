# frozen_string_literal: true

require "rails_helper"

# Chunk 13: VolunteerTasksController.
#   index, show         staff or volunteer-program member (`volunteer_access`)
#   new/create/edit/update/destroy   staff or admin only (`StaffOnly#ensure_staff`)
#   my_tasks                         staff or volunteer-program member (`volunteer_access`)
#   complete_task (POST)             sign-in + staff or the task's creator
RSpec.describe "Volunteer tasks (HTTP contract)", type: :request, mutant_expression: "VolunteerTasksController*" do
  include ContentSpecHelpers

  let(:space) { create(:space) }
  let(:staff) { create(:user, :staff) }
  let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }
  let!(:task) { create(:volunteer_task, title: "Setup crew", space: space, joins: 2, cc: 7, hours: 2) }

  def ivar(name)
    controller.instance_variable_get(name)
  end

  def task_params(overrides = {})
    { volunteer_task: { title: "New task", description: "d", space_id: space.id, joins: 3, category: "Events", cc: 5, hours: 1.5 }.merge(overrides) }
  end

  describe "index and show gate",
    mutant_expression: [
      "VolunteerTasksController#index",
      "VolunteerTasksController#show",
      "VolunteerAreaAccess#deny_volunteer_area",
    ] do
    it "guest: index and show redirect to login" do
      get volunteer_tasks_path
      expect(response).to redirect_to(login_path(back_to: "/volunteer_tasks"))
      get volunteer_task_path(task)
      expect(response).to redirect_to(login_path(back_to: "/volunteer_tasks/#{task.id}"))
    end

    %i[regular role_only].each do |role|
      it "#{role}: index and show redirect to root with an alert" do
        vol_sign_in_as(role)
        get volunteer_tasks_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You cannot access this area.")
        get volunteer_task_path(task)
        expect(response).to redirect_to(root_path)
      end
    end

    %i[volunteer inactive staff admin].each do |role|
      it "#{role}: index and show render" do
        vol_sign_in_as(role)
        get volunteer_tasks_path
        expect(response).to have_http_status(:ok)
        get volunteer_task_path(task)
        expect(response).to have_http_status(:ok)
      end
    end

    it "404s for a missing task" do
      vol_login!(volunteer)
      get volunteer_task_path(id: 999_999)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /volunteer_tasks (index partitions)", mutant_expression: "VolunteerTasksController#index" do
    it "splits open tasks by active Volunteer joins, plus completed tasks" do
      assigned = create(:volunteer_task, title: "assigned")
      create(:volunteer_task_join, :active, volunteer_task: assigned)
      freed = create(:volunteer_task, title: "freed")
      create(:volunteer_task_join, :not_active, volunteer_task: freed)
      staff_only = create(:volunteer_task, title: "staffonly")
      create(:volunteer_task_join, :active_not_volunteer, volunteer_task: staff_only)
      done = create(:volunteer_task, title: "done", status: "completed")
      vol_login!(volunteer)
      get volunteer_tasks_path
      expect(ivar(:@available_volunteer_tasks)).to contain_exactly(task, freed, staff_only)
      expect(ivar(:@assigned_volunteer_tasks)).to contain_exactly(assigned)
      expect(ivar(:@completed_volunteer_tasks)).to contain_exactly(done)
    end
  end

  describe "show", mutant_expression: "VolunteerTasksController#show" do
    it "shows a volunteer their own pending request for the task" do
      req = create(:volunteer_task_request, :not_processed, user: volunteer, volunteer_task: task)
      create(:volunteer_task_request, :approved, user: volunteer, volunteer_task: task)
      vol_login!(volunteer)
      get volunteer_task_path(task)
      expect(ivar(:@volunteer_task_request)).to eq(req)
    end
  end

  describe "staff-only actions: role matrix",
    mutant_expression: [
      "VolunteerTasksController#new",
      "VolunteerTasksController#create",
      "VolunteerTasksController#edit",
      "VolunteerTasksController#update",
      "VolunteerTasksController#destroy",
    ] do
    it "guest: new/create/edit/update/destroy redirect to login and change nothing" do
      get new_volunteer_task_path
      expect(response).to redirect_to(login_path(back_to: "/volunteer_tasks/new"))
      expect { post volunteer_tasks_path, params: task_params }.not_to change(VolunteerTask, :count)
      expect(response.location).to include("/login")
      get edit_volunteer_task_path(task)
      expect(response.location).to include("/login")
      patch volunteer_task_path(task), params: task_params(title: "changed")
      expect(response.location).to include("/login")
      expect(task.reload.title).to eq("Setup crew")
      expect { delete volunteer_task_path(task) }.not_to change(VolunteerTask, :count)
      expect(response.location).to include("/login")
    end

    %i[regular role_only volunteer inactive].each do |role|
      it "#{role}: new/create/edit/update/destroy redirect to root with an alert and change nothing" do
        vol_sign_in_as(role)
        get new_volunteer_task_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You don't have access to that page.")
        expect { post volunteer_tasks_path, params: task_params }.not_to change(VolunteerTask, :count)
        expect(response).to redirect_to(root_path)
        get edit_volunteer_task_path(task)
        expect(response).to redirect_to(root_path)
        patch volunteer_task_path(task), params: task_params(title: "hacked")
        expect(response).to redirect_to(root_path)
        expect(task.reload.title).to eq("Setup crew")
        expect { delete volunteer_task_path(task) }.not_to change(VolunteerTask, :count)
        expect(response).to redirect_to(root_path)
      end
    end

    %i[staff admin].each do |role|
      it "#{role}: new and edit render" do
        vol_sign_in_as(role)
        get new_volunteer_task_path
        expect(response).to have_http_status(:ok)
        get edit_volunteer_task_path(task)
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe "POST /volunteer_tasks (create)", mutant_expression: "VolunteerTasksController#create" do
    before { vol_login!(staff) }

    it "creates the task owned by the staff user, redirects with a notice" do
      expect { post volunteer_tasks_path, params: task_params }.to change(VolunteerTask, :count).by(1)
      expect(response).to redirect_to(volunteer_tasks_path)
      expect(flash[:notice]).to eq("You've successfully created a new Volunteer Task")
      created = VolunteerTask.last
      expect(created.attributes.values_at("title", "user_id", "space_id", "joins", "category", "cc", "status"))
        .to eq(["New task", staff.id, space.id, 3, "Events", 5, "open"])
      expect(created.hours).to eq(1.5)
    end

    it "creates required trainings from certifications_id" do
      trainings = create_list(:training, 2)
      post volunteer_tasks_path, params: task_params.merge(certifications_id: trainings.map(&:id))
      expect(VolunteerTask.last.require_trainings.pluck(:training_id)).to match_array(trainings.map(&:id))
    end

    it "joins listed staff (typed by role) and volunteers (typed Volunteer, joined)" do
      other_staff = create(:user, :admin)
      post volunteer_tasks_path, params: task_params.merge(staff_id: other_staff.id, volunteer_id: [volunteer.id])
      joins = VolunteerTask.last.volunteer_task_joins.order(:id)
      expect(joins.map { |j| [j.user_id, j.user_type, j.active] })
        .to eq([[other_staff.id, "Admin", true], [volunteer.id, "Volunteer", true]])
      expect(joins.map { |j| [j.state, j.state_changed_at, j.state_changed_by_id] }).to eq([["joined", nil, nil]] * 2)
    end

    {
      { title: "" } => "Title This field is required.",
      { cc: -50 } => "Cc must be greater than or equal to 0",
      { joins: 0 } => "Joins must be greater than or equal to 1",
      { status: "bogus" } => "Status Selection is not valid."
    }.each do |attrs, message|
      it "refuses #{attrs.inspect} and creates nothing" do
        expect { post volunteer_tasks_path, params: task_params(**attrs) }.not_to change(VolunteerTask, :count)
        expect(response).to redirect_to(new_volunteer_task_path)
        expect(flash[:alert]).to eq(message)
      end
    end

    { 0 => "must be greater than 0", -3 => "must be greater than 0", "abc" => "is not a number", "" => "is not a number" }.each do |hours, reason|
      it "refuses hours of #{hours.inspect} and creates nothing" do
        expect { post volunteer_tasks_path, params: task_params(hours: hours) }.not_to change(VolunteerTask, :count)
        expect(response).to redirect_to(new_volunteer_task_path)
        expect(flash[:alert]).to eq("Hours #{reason}")
      end
    end

    it "ignores empty values from unselected form fields" do
      training = create(:training)
      post volunteer_tasks_path, params: task_params.merge(staff_id: "", volunteer_id: [""], certifications_id: ["", training.id])
      expect(flash[:notice]).to eq("You've successfully created a new Volunteer Task")
      expect(VolunteerTask.last.volunteer_task_joins).to be_empty
      expect(VolunteerTask.last.require_trainings.pluck(:training_id)).to eq([training.id])
    end

    {
      "an unknown required training" => [{ certifications_id: [0] }, "A required training does not exist."],
      "an unknown staff lead" => [{ staff_id: 0 }, "The staff to add could not be found."],
      "an unknown volunteer" => [{ volunteer_id: [0] }, "The volunteer to add could not be found."]
    }.each do |label, (extra, message)|
      it "refuses #{label} and creates no task, trainings or joins" do
        good_training = create(:training)
        params = task_params.merge(staff_id: create(:user, :admin).id, certifications_id: [good_training.id]).merge(extra)
        counts = -> { [VolunteerTask.count, RequireTraining.count, VolunteerTaskJoin.count] }
        expect { post volunteer_tasks_path, params: params }.not_to change(&counts)
        expect(response).to redirect_to(new_volunteer_task_path)
        expect(flash[:alert]).to eq(message)
      end
    end

    it "creates the task, trainings and joins together" do
      training = create(:training)
      other_staff = create(:user, :admin)
      expect do
        post volunteer_tasks_path, params: task_params.merge(certifications_id: [training.id], staff_id: other_staff.id, volunteer_id: [volunteer.id])
      end.to change(VolunteerTask, :count).by(1).and change(RequireTraining, :count).by(1).and change(VolunteerTaskJoin, :count).by(2)
    end

    it "redirects to root with the missing-param message when volunteer_task is absent" do
      post volunteer_tasks_path, params: {}
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to match(/The form is missing required information/)
    end

    it "attaches an uploaded image as a Photo (max 5 taken)" do
      img = Rack::Test::UploadedFile.new(Rails.root.join("spec/support/assets/avatar.png"), "image/png")
      expect { post volunteer_tasks_path, params: task_params.merge(images: [img]) }.to change(Photo, :count).by(1)
      expect(VolunteerTask.last.photos.count).to eq(1)
    end
  end

  describe "PATCH /volunteer_tasks/:id (update)", mutant_expression: "VolunteerTasksController#update" do
    before { vol_login!(staff) }

    it "updates attributes, redirects to the list with a notice" do
      patch volunteer_task_path(task), params: task_params(title: "Renamed", cc: 99)
      expect(response).to redirect_to(volunteer_tasks_path)
      expect(flash[:notice]).to eq("Volunteer task updated")
      expect(task.reload.attributes.values_at("title", "cc")).to eq(["Renamed", 99])
    end

    it "refuses hours of 0, keeping the task, its required trainings and joins as they were" do
      task.create_certifications([create(:training).id])
      create(:volunteer_task_join, :active, volunteer_task: task)
      patch volunteer_task_path(task), params: task_params(title: "Renamed", hours: 0)
      expect(response).to redirect_to(edit_volunteer_task_path(task))
      expect(flash[:alert]).to eq("Hours must be greater than 0")
      expect(task.reload.attributes.values_at("title", "hours")).to eq(["Setup crew", 2])
      expect(task.require_trainings.count).to eq(1)
      expect(task.volunteer_task_joins.count).to eq(1)
    end

    {
      "an oversized photo" => [-> { content_png_upload_of_size(Photo::MAX_IMAGE_SIZE + 1) }, "is larger than 10 MB"],
      "a picture in an unaccepted format" => [-> { content_bmp_upload }, "Image"],
      "a file that is not a picture" => [-> { content_named_upload("x.png", content: "not an image", type: "image/png") }, "could not be read"]
    }.each do |label, (upload, message)|
      it "refuses #{label} on update, saving no other change and showing the message" do
        expect do
          patch volunteer_task_path(task), params: task_params(title: "Renamed").merge(images: [instance_exec(&upload)])
        end.not_to change(Photo, :count)
        expect(task.reload.title).to eq("Setup crew")
        expect(response).to redirect_to(edit_volunteer_task_path(task))
        expect(flash[:alert]).to start_with("The volunteer task was not saved.").and include(message)
        expect(flash[:notice]).to be_nil
      end

      it "refuses #{label} on create, creating no task" do
        expect do
          post volunteer_tasks_path, params: task_params.merge(images: [instance_exec(&upload)])
        end.not_to change { [VolunteerTask.count, Photo.count] }
        expect(response).to redirect_to(new_volunteer_task_path)
        expect(flash[:alert]).to start_with("The volunteer task was not saved.").and include(message)
        expect(flash[:notice]).to be_nil
      end
    end

    it "keeps a ticked photo when a new photo in the same request is refused" do
      photo = create(:photo, volunteer_task: task)
      patch volunteer_task_path(task),
            params: task_params.merge(images: [content_bmp_upload], deleteimages: "#{photo.id},")
      expect(Photo.exists?(photo.id)).to be(true)
      expect(photo.reload.image).to be_attached
    end

    describe "removing ticked photos" do
      def named_photo(filename, on: task)
        png = Rails.root.join("spec/support/assets/avatar.png")
        image = Rack::Test::UploadedFile.new(png, "image/png", original_filename: filename)
        create(:photo, volunteer_task: on, image: image)
      end

      let!(:short) { named_photo("a.png") }
      let!(:long) { named_photo("aa.png") }

      def remaining_names
        task.photos.reload.map { |photo| photo.image.filename.to_s }.sort
      end

      it "removes only the photo whose id the form sent" do
        expect { patch volunteer_task_path(task), params: task_params.merge(deleteimages: "#{long.id},") }
          .to change(Photo, :count).by(-1)
        expect(remaining_names).to eq(["a.png"])
        expect(short.reload.image).to be_attached
      end

      it "removes a photo whose file name contains a comma" do
        comma = named_photo("before,after.png")
        expect { patch volunteer_task_path(task), params: task_params.merge(deleteimages: "#{comma.id},") }
          .to change(Photo, :count).by(-1)
        expect(Photo.exists?(comma.id)).to be(false)
        expect(remaining_names).to eq(["a.png", "aa.png"])
      end

      it "removes every photo the form sent, and keeps the others" do
        named_photo("b.png")
        patch volunteer_task_path(task), params: task_params.merge(deleteimages: "#{short.id},#{long.id},")
        expect(remaining_names).to eq(["b.png"])
      end

      it "removes nothing for an id of another task's photo or one that does not exist" do
        other = named_photo("a.png", on: create(:volunteer_task))
        missing = reserve_id(Photo)
        expect { patch volunteer_task_path(task), params: task_params.merge(deleteimages: "#{other.id},#{missing},") }
          .not_to change(Photo, :count)
        expect(other.reload.image).to be_attached
        expect(remaining_names).to eq(["a.png", "aa.png"])
      end

      it "removes nothing for a sent file name" do
        expect { patch volunteer_task_path(task), params: task_params.merge(deleteimages: "a.png,") }
          .not_to change(Photo, :count)
      end

      it "removes nothing and saves the form when the field is blank" do
        expect { patch volunteer_task_path(task), params: task_params(title: "Renamed").merge(deleteimages: "") }
          .not_to change(Photo, :count)
        expect(task.reload.title).to eq("Renamed")
      end
    end

    it "edits the other fields of a stored 36 hour task" do
      task.update!(hours: 36)
      patch volunteer_task_path(task), params: task_params(title: "Renamed", hours: 36)
      expect(flash[:notice]).to eq("Volunteer task updated")
      expect(task.reload.attributes.values_at("title", "hours")).to eq(["Renamed", 36])
    end

    it "replaces required trainings, and clears them when certifications_id is absent" do
      old = create(:training)
      task.create_certifications([old.id])
      fresh = create(:training)
      patch volunteer_task_path(task), params: task_params.merge(certifications_id: [fresh.id])
      expect(task.require_trainings.reload.pluck(:training_id)).to eq([fresh.id])
      patch volunteer_task_path(task), params: task_params
      expect(task.require_trainings.reload).to be_empty
    end

    it "adds staff typed by their role and applies the whole edit together" do
      admin = create(:user, :admin)
      trainings = create_list(:training, 2)
      patch volunteer_task_path(task),
            params: task_params(title: "Renamed").merge(staff_id: admin.id, certifications_id: trainings.map(&:id))
      expect(flash[:notice]).to eq("Volunteer task updated")
      expect(task.reload.title).to eq("Renamed")
      expect(task.require_trainings.pluck(:training_id)).to match_array(trainings.map(&:id))
      expect(task.volunteer_task_joins.pluck(:user_id, :user_type, :active)).to eq([[admin.id, "Admin", true]])
    end

    it "adds and removes joins" do
      keep = create(:volunteer_task_join, :active, volunteer_task: task, user: volunteer)
      gone = create(:volunteer_task_join, :active, volunteer_task: task)
      new_volunteer = create(:user, :volunteer_with_volunteer_program)
      patch volunteer_task_path(task),
            params: task_params.merge(volunteer_id: [new_volunteer.id], remove_volunteer_id: [gone.user_id])
      expect(task.volunteer_task_joins.joined.pluck(:user_id)).to contain_exactly(keep.user_id, new_volunteer.id)
      expect(gone.reload).to have_attributes(active: false, state: "removed", state_changed_by_id: staff.id)
    end

    describe "a refused edit changes nothing" do
      let(:old_training) { create(:training) }
      let(:joined) { create(:user, :volunteer_with_volunteer_program) }
      let(:snapshot) do
        lambda {
          [task.reload.attributes.values_at("title", "cc", "user_id"),
           task.require_trainings.pluck(:training_id).sort,
           task.volunteer_task_joins.pluck(:user_id, :user_type, :active).sort]
        }
      end

      before do
        task.update!(user_id: staff.id)
        task.create_certifications([old_training.id])
        create(:volunteer_task_join, volunteer_task: task, user: staff, user_type: "Staff")
        create(:volunteer_task_join, :active, volunteer_task: task, user: joined)
      end

      def refuse_edit(message, extra)
        before_edit = snapshot.call
        patch volunteer_task_path(task), params: task_params(title: "Renamed", cc: 1).merge(certifications_id: [create(:training).id]).merge(extra)
        expect(response).to redirect_to(edit_volunteer_task_path(task))
        expect(flash[:alert]).to eq(message)
        expect(snapshot.call).to eq(before_edit)
      end

      it "when a training to require does not exist" do
        refuse_edit("A required training does not exist.", certifications_id: [0])
      end

      it "when a user to add as staff does not exist" do
        refuse_edit("The staff to add could not be found.", staff_id: [0])
      end

      it "when a user to add as a volunteer does not exist, after a valid staff add" do
        refuse_edit("The volunteer to add could not be found.", staff_id: [create(:user, :admin).id], volunteer_id: [0])
      end

      it "when a staff member to remove is not joined, after a valid removal" do
        refuse_edit("The staff to remove is not on this task.", remove_volunteer_id: [joined.id], remove_staff_id: [create(:user, :admin).id])
      end

      it "when a volunteer to remove is not joined" do
        refuse_edit("The volunteer to remove is not on this task.", remove_volunteer_id: [create(:user, :volunteer).id])
      end

      it "when the creator is removed and nobody else is joined" do
        task.volunteer_task_joins.where.not(user_id: staff.id).destroy_all
        refuse_edit("There must be at least one staff member assigned to this task.", remove_staff_id: [staff.id])
      end
    end

    it "keeps a removed user's joins as inactive history and touches no other row" do
      history = create(:volunteer_task_join, :not_active, volunteer_task: task, user: volunteer)
      current = create(:volunteer_task_join, :active, volunteer_task: task, user: volunteer)
      other = create(:volunteer_task_join, :active, volunteer_task: task)
      old_stamp = history.reload.updated_at
      expect do
        patch volunteer_task_path(task), params: task_params.merge(remove_volunteer_id: [volunteer.id])
      end.not_to change(VolunteerTaskJoin, :count)
      expect(flash[:notice]).to eq("Volunteer task updated")
      expect(current.reload).to have_attributes(active: false, state: "removed", state_changed_by_id: staff.id)
      expect(other.reload.state).to eq("joined")
      expect(history.reload.attributes.values_at("active", "updated_at")).to eq([false, old_stamp])
    end

    it "treats a user with only inactive joins as not on the task" do
      create(:volunteer_task_join, :not_active, volunteer_task: task, user: volunteer)
      patch volunteer_task_path(task), params: task_params.merge(remove_volunteer_id: [volunteer.id])
      expect(flash[:alert]).to eq("The volunteer to remove is not on this task.")
      expect(task.volunteer_task_joins.count).to eq(1)
    end

    it "deactivates the creator's joins when handing the task over" do
      other = create(:user, :admin)
      task.update!(user_id: staff.id)
      old = create(:volunteer_task_join, :not_active, volunteer_task: task, user: staff)
      mine = create(:volunteer_task_join, volunteer_task: task, user: staff, user_type: "Staff")
      create(:volunteer_task_join, :not_active, volunteer_task: task, user: other)
      create(:volunteer_task_join, volunteer_task: task, user: other, user_type: "Admin")
      patch volunteer_task_path(task), params: task_params.merge(remove_staff_id: [staff.id])
      expect(task.reload.user_id).to eq(other.id)
      expect([old, mine].map { |j| j.reload.active }).to eq([false, false])
      expect(mine.state).to eq("left")
      expect(task.volunteer_task_joins.count).to eq(4)
    end

    it "lists only active joins on the edit and show pages, and offers a removed user again" do
      gone = create(:volunteer_task_join, :not_active, volunteer_task: task, user: volunteer)
      kept = create(:volunteer_task_join, :active, volunteer_task: task, user: create(:user, :volunteer_with_volunteer_program))
      get edit_volunteer_task_path(task)
      expect(ivar(:@volunteers_in_task)).to contain_exactly(kept.user)
      expect(ivar(:@volunteers_available)).to include(gone.user)
      get volunteer_task_path(task)
      expect(response.body).to include(kept.user.name.titleize)
      expect(response.body).not_to include(gone.user.name.titleize)
    end

    it "shows the failing record's message when a join cannot be saved" do
      allow_any_instance_of(VolunteerTaskJoin).to receive(:save) do |join|
        join.errors.add(:base, "Join is invalid")
        false
      end
      patch volunteer_task_path(task), params: task_params(title: "Renamed").merge(volunteer_id: [volunteer.id])
      expect(flash[:alert]).to eq("Join is invalid")
      expect(task.reload.title).to eq("Setup crew")
    end

    it "hands the task to another joined user when the creator is removed" do
      other = create(:user, :admin)
      task.update!(user_id: staff.id)
      create(:volunteer_task_join, volunteer_task: task, user: staff, user_type: "Staff")
      create(:volunteer_task_join, volunteer_task: task, user: other, user_type: "Admin")
      patch volunteer_task_path(task), params: task_params.merge(remove_staff_id: [staff.id])
      expect(response).to redirect_to(volunteer_tasks_path)
      expect(task.reload.user_id).to eq(other.id)
      expect(task.volunteer_task_joins.active.pluck(:user_id)).to eq([other.id])
      expect(task.volunteer_task_joins.count).to eq(2)
    end

    it "404s for a missing task" do
      patch volunteer_task_path(id: 999_999), params: task_params
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "DELETE /volunteer_tasks/:id", mutant_expression: "VolunteerTasksController#destroy" do
    before { vol_login!(staff) }

    it "destroys a task without hours or CC, with its required trainings, joins and requests" do
      task.create_certifications([create(:training).id])
      create(:volunteer_task_join, :active, volunteer_task: task)
      create(:volunteer_task_request, :approved, volunteer_task: task)
      expect { delete volunteer_task_path(task) }.to change(VolunteerTask, :count).by(-1)
      expect(response).to redirect_to(volunteer_tasks_path)
      expect(flash[:notice]).to eq("Volunteer Task Deleted")
      expect([RequireTraining, VolunteerTaskJoin, VolunteerTaskRequest].map { |m| m.where(volunteer_task_id: task.id).count })
        .to eq([0, 0, 0])
    end

    it "refuses to delete a task with only a pending hour, keeping the hour, and says why" do
      hour = create(:volunteer_hour, :not_processed, volunteer_task: task)
      expect { delete volunteer_task_path(task) }.not_to change(VolunteerTask, :count)
      expect(hour.reload.volunteer_task_id).to eq(task.id)
      expect(flash[:alert]).to eq(
        "The volunteer task was not deleted. This task has volunteer hours or CC recorded and cannot be deleted."
      )
    end

    # awarded hours and CC are kept: the delete is refused with a message and nothing changes
    it "refuses to delete a task with awarded hours and CC, keeping every row and the wallet" do
      awardee = create(:user, :volunteer_with_volunteer_program)
      task.create_certifications([create(:training).id])
      create(:volunteer_task_join, :active, volunteer_task: task)
      create(:volunteer_hour, :approved1, user: awardee, volunteer_task: task)
      create(:cc_money, user: awardee, volunteer_task: task, cc: 40)
      counts = -> { [VolunteerTask, RequireTraining, VolunteerTaskJoin, VolunteerHour, CcMoney].map(&:count) }
      expect { delete volunteer_task_path(task) }.not_to change(&counts)
      expect(response).to redirect_to(volunteer_tasks_path)
      expect(flash[:alert]).to eq(
        "The volunteer task was not deleted. This task has volunteer hours or CC recorded and cannot be deleted."
      )
      expect(awardee.get_total_hours).to eq(10)
      expect(awardee.get_total_cc).to eq(40)
      expect(awardee.reload.get_total_cc).to eq(40)
    end

    it "refuses to delete a task with only a CC money row" do
      create(:cc_money, volunteer_task: task)
      expect { delete volunteer_task_path(task) }.not_to change(VolunteerTask, :count)
      expect(flash[:alert]).to include("cannot be deleted")
    end

    it "says in French why the task was not deleted" do
      create(:cc_money, volunteer_task: task)
      delete volunteer_task_path(task, locale: "fr")
      expect(flash[:alert]).to eq(
        "La tâche de bénévolat n'a pas été supprimée. " \
        "Des heures de bénévolat ou des CC sont enregistrés pour cette tâche; elle ne peut pas être supprimée."
      )
    end

    it "404s for a missing task" do
      delete volunteer_task_path(id: 999_999)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /volunteer_tasks/complete_task", mutant_expression: "VolunteerTasksController#complete_task" do
    # POST only, and only staff/admin or the task's creator may complete a task
    it "is not reachable by GET" do
      vol_login!(staff)
      get "/volunteer_tasks/complete_task", params: { id: task.id }
      expect(task.reload.status).to eq("open")
      expect(response).not_to redirect_to(my_tasks_volunteer_tasks_path)
    end

    it "redirects a guest to login and leaves the task open" do
      post complete_task_volunteer_tasks_path(id: task.id)
      expect(response).to redirect_to(login_path)
      expect(task.reload.status).to eq("open")
    end

    [
      ["a regular user", ->(_) { FactoryBot.create(:user, :regular_user) }],
      ["a volunteer who is not the creator", ->(ex) { ex.volunteer }]
    ].each do |label, user|
      it "refuses #{label}" do
        vol_login!(user.call(self))
        post complete_task_volunteer_tasks_path(id: task.id)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You cannot access this area.")
        expect(task.reload.status).to eq("open")
      end
    end

    it "lets staff complete the task and redirects to my_tasks, with no flash" do
      vol_login!(staff)
      post complete_task_volunteer_tasks_path(id: task.id)
      expect(response).to redirect_to(my_tasks_volunteer_tasks_path)
      expect(task.reload.status).to eq("completed")
      expect(flash.to_h).to be_empty
    end

    it "lets an admin complete the task" do
      vol_login!(create(:user, :admin))
      post complete_task_volunteer_tasks_path(id: task.id)
      expect(task.reload.status).to eq("completed")
    end

    it "lets the task's creator (a volunteer) complete it" do
      task.update!(user: volunteer)
      vol_login!(volunteer)
      post complete_task_volunteer_tasks_path(id: task.id)
      expect(task.reload.status).to eq("completed")
    end

    it "404s for a missing task" do
      vol_login!(staff)
      post complete_task_volunteer_tasks_path(id: 999_999)
      expect(response).to have_http_status(:not_found)
    end

    it "does not touch joins, requests, hours or CC money" do
      create(:volunteer_task_join, :active, volunteer_task: task)
      vol_login!(staff)
      expect { post complete_task_volunteer_tasks_path(id: task.id) }
        .not_to change { [VolunteerTaskJoin.active.count, VolunteerHour.count, CcMoney.count] }
    end
  end

  describe "GET /volunteer_tasks/my_tasks", mutant_expression: "VolunteerTasksController#my_tasks" do
    it "guest: redirects to login" do
      get my_tasks_volunteer_tasks_path
      expect(response).to redirect_to(login_path(back_to: "/volunteer_tasks/my_tasks"))
    end

    %i[regular role_only].each do |role|
      it "#{role}: redirects to root with an alert" do
        vol_sign_in_as(role)
        get my_tasks_volunteer_tasks_path
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("You cannot access this area.")
      end
    end

    %i[volunteer staff].each do |role|
      it "#{role}: renders" do
        vol_sign_in_as(role)
        get my_tasks_volunteer_tasks_path
        expect(response).to have_http_status(:ok)
      end
    end

    it "lists the user's active joined tasks and approved requests" do
      create(:volunteer_task_join, :active, volunteer_task: task, user: volunteer)
      other = create(:volunteer_task)
      create(:volunteer_task_join, :not_active, volunteer_task: other, user: volunteer)
      done = create(:volunteer_task_request, :approved, user: volunteer)
      create(:volunteer_task_request, :not_processed, user: volunteer)
      vol_login!(volunteer)
      get my_tasks_volunteer_tasks_path
      expect(ivar(:@your_volunteer_tasks)).to eq([task])
      expect(ivar(:@completed_task_requests)).to contain_exactly(done)
    end
  end

  describe "who the staff pickers offer", mutant_expression: "VolunteerTasksController#edit" do
    let!(:other_admin) { create(:user, :admin) }
    let!(:regular) { create(:user, :regular_user) }
    let!(:gone_staff) { create(:user, :staff, deleted: true) }

    it "offers staff and admins who are not on the task, never regular users or deleted staff" do
      vol_login!(staff)
      get edit_volunteer_task_path(task)
      available = ivar(:@staff_available).pluck(:id)
      expect(available).to include(other_admin.id, staff.id)
      expect(available).not_to include(regular.id, gone_staff.id)
    end
  end

  describe "the header's Create Task button", mutant_expression: "VolunteerTasksController#index" do
    it "is not offered to a volunteer" do
      vol_login!(volunteer)

      get volunteer_tasks_path

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include(%(href="#{new_volunteer_task_path}"))
      expect(response.body).not_to include("Create Task")
    end

    it "is offered to staff" do
      vol_login!(staff)

      get volunteer_tasks_path

      expect(response.body).to include(%(href="#{new_volunteer_task_path}"))
      expect(response.body).to include("Create Task")
    end
  end
end
