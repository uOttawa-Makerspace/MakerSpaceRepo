# frozen_string_literal: true

require "rails_helper"

# What the volunteer task page (show) and the staff edit page put in front of the viewer: the people on the task and
# the people who could be added, the required certifications, the five-photo gallery and the viewer's own pending
# completion request.
RSpec.describe "Volunteer task pages", type: :request do
  include Capybara::RSpecMatchers

  let(:staff) { create(:user, :staff) }
  let(:volunteer) { create(:user, :volunteer_with_volunteer_program) }
  let!(:task) { create(:volunteer_task, title: "Setup crew", space: create(:space)) }

  def page_html
    Capybara.string(response.body)
  end

  # The options that are people or certifications; the empty prompt option is not one.
  def options_of(select_name)
    page_html.all("select[name='#{select_name}[]'] option").reject { |option| option[:value].blank? }
  end

  def option_labels(select_name) = options_of(select_name).map(&:text)

  def option_values(select_name) = options_of(select_name).map { |option| option[:value] }

  def join!(user, user_type, state: "joined", active: true)
    create(:volunteer_task_join, volunteer_task: task, user: user, user_type: user_type, state: state, active: active)
  end

  describe "show", mutant_expression: "VolunteerTasksController#show" do
    let(:assigned_volunteer) { create(:user, :volunteer_with_volunteer_program) }

    before { join!(volunteer, "Volunteer") }

    describe "the viewer's own completion request" do
      it "offers the submit button while the viewer has no request for the task" do
        create(:volunteer_task_request, :not_processed, user: assigned_volunteer, volunteer_task: task)
        vol_login!(volunteer)

        get volunteer_task_path(task)

        expect(response.body).to include("Submit Task as Complete")
        expect(response.body).not_to include("Completion Under Review")
      end

      it "shows the viewer's pending request as under review" do
        create(:volunteer_task_request, :not_processed, user: volunteer, volunteer_task: task)
        vol_login!(volunteer)

        get volunteer_task_path(task)

        expect(response.body).to include("Completion Under Review")
        expect(response.body).not_to include("Submit Task as Complete")
      end

      it "offers the submit button again when the viewer's request on the task was already processed" do
        create(:volunteer_task_request, :approved, user: volunteer, volunteer_task: task)
        create(:volunteer_task_request, :rejected, user: volunteer, volunteer_task: task)
        vol_login!(volunteer)

        get volunteer_task_path(task)

        expect(response.body).to include("Submit Task as Complete")
        expect(response.body).not_to include("Completion Under Review")
      end

      it "ignores the viewer's pending request on another task" do
        create(:volunteer_task_request, :not_processed, user: volunteer, volunteer_task: create(:volunteer_task))
        vol_login!(volunteer)

        get volunteer_task_path(task)

        expect(response.body).to include("Submit Task as Complete")
      end
    end

    describe "what a viewer who is not staff sees" do
      it "shows the admin-assigned notice and no edit link to a volunteer who is not on the task" do
        other = create(:user, :volunteer_with_volunteer_program)
        vol_login!(other)

        get volunteer_task_path(task)

        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Admin-Assigned Task")
        expect(page_html).not_to have_link(href: edit_volunteer_task_path(task))
        expect(response.body).not_to include("Submit Task as Complete")
      end

      it "gives staff the edit link and no admin-assigned notice" do
        vol_login!(staff)

        get volunteer_task_path(task)

        expect(page_html).to have_link(href: edit_volunteer_task_path(task))
        expect(response.body).not_to include("Admin-Assigned Task")
      end
    end

    describe "the required certifications" do
      it "lists each required certification and not the ones the task does not require" do
        required = create(:training, name_en: "Laser Cutting", name_fr: "Decoupe laser")
        create(:training, name_en: "Soldering", name_fr: "Soudure")
        create(:require_training, volunteer_task: task, training: required)
        vol_login!(staff)

        get volunteer_task_path(task)

        expect(response.body).to include("Laser cutting", "Prerequisite Certification")
        expect(response.body).not_to include("Soldering", "No Prerequisites Required")
      end

      it "says no prerequisites are required when the task has none" do
        create(:training, name_en: "Soldering", name_fr: "Soudure")
        vol_login!(staff)

        get volunteer_task_path(task)

        expect(response.body).to include("No Prerequisites Required")
        expect(response.body).not_to include("Soldering")
      end
    end

    describe "the reference photos" do
      it "shows at most five of the task's photos, counted as five" do
        6.times { create(:photo, volunteer_task: task) }
        vol_login!(staff)

        get volunteer_task_path(task)

        expect(response.body).to include("Reference Photos (5)")
        expect(page_html).to have_css("#photo-slide img", count: 5)
      end

      it "leaves out a photo with no picture attached" do
        create(:photo, volunteer_task: task).image.detach
        create(:photo, volunteer_task: task)
        vol_login!(staff)

        get volunteer_task_path(task)

        expect(response.body).to include("Reference Photos (1)")
        expect(page_html).to have_css("#photo-slide img", count: 1)
      end

      it "shows every photo when the task has fewer than five" do
        2.times { create(:photo, volunteer_task: task) }
        create(:photo)
        vol_login!(staff)

        get volunteer_task_path(task)

        expect(response.body).to include("Reference Photos (2)")
        expect(page_html).to have_css("#photo-slide img", count: 2)
      end

      it "shows no gallery when the task has no photos" do
        vol_login!(staff)

        get volunteer_task_path(task)

        expect(response.body).not_to include("Reference Photos")
        expect(page_html).not_to have_css("#photo-slide")
      end
    end
  end

  describe "edit", mutant_expression: "VolunteerTasksController#edit" do
    let!(:staff_on_task) { create(:user, :staff, name: "Sam Onstaff") }
    let!(:admin_on_task) { create(:user, :admin, name: "Ada Onadmin") }
    let!(:staff_free) { create(:user, :staff, name: "Fay Freestaff") }
    let!(:admin_free) { create(:user, :admin, name: "Al Freeadmin") }
    let!(:volunteer_on_task) { create(:user, :volunteer_with_volunteer_program, name: "Vic Ontask") }
    let!(:volunteer_free) { create(:user, :volunteer_with_volunteer_program, name: "Val Freevol") }
    let!(:volunteer_left) { create(:user, :volunteer_with_volunteer_program, name: "Lee Leftvol") }
    let!(:regular) { create(:user, :regular_user, name: "Reg Regular") }

    before do
      join!(staff_on_task, "Staff")
      join!(admin_on_task, "Admin")
      join!(volunteer_on_task, "Volunteer")
      join!(volunteer_left, "Volunteer", state: "left", active: false)
      vol_login!(staff)
    end

    it "offers the staff and admins who are not on the task, and only them" do
      get edit_volunteer_task_path(task)

      expect(option_labels("staff_id")).to contain_exactly("Fay Freestaff", "Al Freeadmin", staff.name)
      expect(option_values("staff_id")).to include(staff_free.id.to_s, admin_free.id.to_s)
    end

    it "offers the volunteers who are not on the task, including one who left, and only them" do
      get edit_volunteer_task_path(task)

      expect(option_labels("volunteer_id")).to contain_exactly("Val Freevol", "Lee Leftvol")
      expect(option_values("volunteer_id")).to contain_exactly(volunteer_free.id.to_s, volunteer_left.id.to_s)
    end

    it "does not offer a volunteer whose only program is another one" do
      developer = create(:user, :regular_user, name: "Dev Developer")
      Program.create!(user_id: developer.id, program_type: Program::DEV_PROGRAM)

      get edit_volunteer_task_path(task)

      expect(option_labels("volunteer_id")).not_to include("Dev Developer")
    end

    it "does not offer to remove staff whose join has ended" do
      join!(staff_free, "Staff", state: "left", active: false)

      get edit_volunteer_task_path(task)

      expect(option_labels("remove_staff_id")).to contain_exactly("Sam Onstaff", "Ada Onadmin")
    end

    it "offers to remove the joined staff and admins, and only them" do
      get edit_volunteer_task_path(task)

      expect(option_labels("remove_staff_id")).to contain_exactly("Sam Onstaff", "Ada Onadmin")
      expect(option_values("remove_staff_id")).to contain_exactly(staff_on_task.id.to_s, admin_on_task.id.to_s)
    end

    it "offers to remove the joined volunteers, and only them" do
      get edit_volunteer_task_path(task)

      expect(option_labels("remove_volunteer_id")).to eq(["Vic Ontask"])
      expect(option_values("remove_volunteer_id")).to eq([volunteer_on_task.id.to_s])
    end

    it "offers no removal list when nobody of that kind is on the task" do
      VolunteerTaskJoin.where(user_type: %w[Staff Admin]).delete_all

      get edit_volunteer_task_path(task)

      expect(page_html).not_to have_css("select[name='remove_staff_id[]']")
      expect(page_html).to have_css("select[name='remove_volunteer_id[]']")
    end

    it "offers no volunteer removal list when no volunteer is on the task" do
      VolunteerTaskJoin.where(user_type: "Volunteer").delete_all

      get edit_volunteer_task_path(task)

      expect(page_html).not_to have_css("select[name='remove_volunteer_id[]']")
      expect(page_html).to have_css("select[name='remove_staff_id[]']")
    end

    it "lists every certification and marks the required ones as selected" do
      required = create(:training, name_en: "Laser Cutting", name_fr: "Decoupe laser")
      other = create(:training, name_en: "Soldering", name_fr: "Soudure")
      create(:require_training, volunteer_task: task, training: required)

      get edit_volunteer_task_path(task)

      expect(option_values("certifications_id")).to include(required.id.to_s, other.id.to_s)
      selected = page_html.all("select[name='certifications_id[]'] option[selected]").map { |option| option[:value] }
      expect(selected).to eq([required.id.to_s])
    end

    it "offers the five categories and selects the task's own" do
      task.update!(category: "Workshops")

      get edit_volunteer_task_path(task)

      options = page_html.all("select[name='volunteer_task[category]'] option").map(&:text)
      expect(options).to include("Events", "Projects", "Supervising", "Workshops", "Other")
      expect(page_html.all("select[name='volunteer_task[category]'] option[selected]").map(&:text)).to eq(["Workshops"])
    end
  end
end
