# frozen_string_literal: true

require "rails_helper"

# Chunk 16: ProjectKitsController (a DevelopmentProgramsController subclass,
# so `grant_access` = signed_in applies first, then `only_admin_access` for
# new/create/destroy/mark_delivered/populate_kit_users). index is open to
# any signed-in user. (The older controller spec covers the happy paths.)
RSpec.describe "Project kits (HTTP contract)", type: :request, mutant_expression: "ProjectKitsController*" do
  include ContentSpecHelpers
  include FailingMailServer

  let(:recipient) { create(:user, :volunteer_with_dev_program) }
  let!(:project) { create(:proficient_project, :with_kit, title: "Kit project") }
  let(:kit_params) { { project_kit: { user_id: recipient.id, proficient_project_id: project.id } } }
  let!(:kit) { create(:project_kit, user: recipient, proficient_project: project) }

  describe "guests" do
    it "are redirected to login everywhere and nothing changes" do
      get project_kits_path
      expect(response).to redirect_to(login_path(back_to: "/project_kits"))
      expect { post project_kits_path, params: kit_params }
        .not_to change(ProjectKit, :count)
      expect { delete project_kit_path(kit) }.not_to change(ProjectKit, :count)
      patch project_kit_mark_delivered_path(kit)
      expect(kit.reload.delivered).to be_falsey
      expect(response.location).to include("/login")
    end
  end

  describe "GET index", mutant_expression: "ProjectKitsController#index" do
    it "shows a regular user only their own kits" do
      mine = create(:project_kit, user: create(:user, :regular_user), proficient_project: project)
      content_login!(mine.user)
      get project_kits_path
      expect(response).to have_http_status(:ok)
    end

    %i[staff admin].each do |role|
      it "renders for #{role}" do
        content_sign_in_as(role)
        get project_kits_path
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe "admin-only actions" do
    it "sends a regular user home with the no-access message, changing nothing" do
      content_login!(recipient)
      get new_project_kit_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      expect { post project_kits_path, params: kit_params }
        .not_to change(ProjectKit, :count)
      expect { delete project_kit_path(kit) }.not_to change(ProjectKit, :count)
      patch project_kit_mark_delivered_path(kit)
      expect(kit.reload.delivered).to be_falsey
    end

    it "sends staff home with the no-access message, creating, changing and mailing nothing" do
      content_sign_in_as(:staff)
      ActionMailer::Base.deliveries.clear
      get new_project_kit_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
      kit_params = { project_kit: { user_id: recipient.id, proficient_project_id: project.id } }
      expect { post project_kits_path, params: kit_params }.not_to change(ProjectKit, :count)
      expect(response).to redirect_to(root_path)
      expect { delete project_kit_path(kit) }.not_to change(ProjectKit, :count)
      expect(response).to redirect_to(root_path)
      patch project_kit_mark_delivered_path(kit)
      expect(response).to redirect_to(root_path)
      expect(kit.reload.delivered).to be_falsey
      get populate_kit_users_project_kits_path, params: { search: recipient.name }
      expect(response).to redirect_to(root_path)
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "shows staff their own kits but not the table of all kits" do
      content_sign_in_as(:staff)
      get project_kits_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("All Kits")
    end

    it "shows an admin the table of all kits with its delete button" do
      content_sign_in_as(:admin)
      get project_kits_path
      expect(response.body).to include("All Kits").and include(project_kit_path(kit))
    end

    describe "as admin" do
      before { content_sign_in_as(:admin) }

      it "renders new listing only projects with a kit" do
        create(:proficient_project, title: "No kit project")
        get new_project_kit_path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Kit project")
        expect(response.body).not_to include("No kit project")
      end

      it "creates a kit and emails the recipient" do
        ActionMailer::Base.deliveries.clear
        expect do
          perform_enqueued_jobs do
            post project_kits_path, params: kit_params
          end
        end.to change(ProjectKit, :count).by(1)
        expect(response).to redirect_to(project_kits_path)
        expect(flash[:notice]).to eq("The kit for #{recipient.name} has been created !")
        mail = ActionMailer::Base.deliveries.last
        expect(mail.to).to eq([recipient.email])
        expect(mail.subject).to eq("Your proficient project kit order")
      end

      it "shows the success page for a saved kit when the mail server refuses the mail" do
        ActionMailer::Base.deliveries.clear
        expect do
          with_failing_mail_server do
            post project_kits_path, params: kit_params
          end
        end.to change(ProjectKit, :count).by(1)
        expect(response).to redirect_to(project_kits_path)
        expect(flash[:notice]).to eq("The kit for #{recipient.name} has been created !")
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[recipient.email]])
      end

      it "alerts and sends no mail when the kit is invalid" do
        ActionMailer::Base.deliveries.clear
        expect do
          perform_enqueued_jobs do
            post project_kits_path, params: { project_kit: { user_id: recipient.id, proficient_project_id: "" } }
          end
        end.not_to change(ProjectKit, :count)
        expect(flash[:alert]).to eq("The kit was not created. Proficient project This field is required.")
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries).to be_empty
      end

      it "creates a second kit for the same user and project (no uniqueness) and for a project without has_project_kit" do
        plain = create(:proficient_project, title: "Plain")
        expect do
          2.times { post project_kits_path, params: kit_params }
          post project_kits_path, params: { project_kit: { user_id: recipient.id, proficient_project_id: plain.id } }
        end.to change(ProjectKit, :count).by(3)
      end

      it "alerts and sends no mail for a project id that does not exist" do
        ActionMailer::Base.deliveries.clear
        expect do
          post project_kits_path, params: { project_kit: { user_id: recipient.id, proficient_project_id: 0 } }
        end.not_to change(ProjectKit, :count)
        expect(response).to redirect_to(project_kits_path)
        expect(flash[:alert]).to eq("The kit was not created. Proficient project This field is required.")
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries).to be_empty
      end

      it "a GET (e.g. a cross-site link) does not mark the kit delivered" do
        get "/project_kits/#{kit.id}/mark_delivered"
        expect(response).to have_http_status(:not_found)
        expect(kit.reload.delivered).to be_falsey
      end

      it "marks delivered (PATCH) and alerts for an unknown id" do
        patch project_kit_mark_delivered_path(kit)
        expect(kit.reload.delivered).to be(true)
        expect(flash[:notice]).to eq("The kit has been marked as delivered.")
        patch project_kit_mark_delivered_path(0)
        expect(flash[:alert]).to eq("Project kit ID was not found.")
      end

      it "marks the kit of a deleted account delivered", mutant_expression: "ProjectKitsController#mark_delivered" do
        recipient.soft_delete!

        patch project_kit_mark_delivered_path(kit)

        expect(kit.reload.delivered).to be(true)
        expect(flash[:notice]).to eq("The kit has been marked as delivered.")
      end

      it "says why a kit was not marked delivered", mutant_expression: "ProjectKitsController#mark_delivered" do
        kit.update_columns(proficient_project_id: nil)

        patch project_kit_mark_delivered_path(kit)

        expect(kit.reload.delivered).to be_falsey
        expect(flash[:notice]).to be_nil
        expect(flash[:alert]).to eq("The kit was not marked as delivered. Proficient project This field is required.")
      end

      it "creates no kit for a deleted account" do
        recipient.soft_delete!

        expect { post project_kits_path, params: kit_params }.not_to change(ProjectKit, :count)
        expect(flash[:alert]).to eq("The kit was not created. User This field is required.")
      end

      it "deletes a kit; an unknown id 404s" do
        expect { delete project_kit_path(kit) }.to change(ProjectKit, :count).by(-1)
        expect(flash[:notice]).to eq("The kit has been deleted")
        delete project_kit_path(0)
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe "GET populate_kit_users", mutant_expression: "ProjectKitsController#populate_kit_users" do
    it "lists the matching users to an admin, with id, name and username only" do
      target = create(:user, :regular_user, name: "Kitty Searchable")
      content_sign_in_as(:admin)
      get populate_kit_users_project_kits_path, params: { search: "kitty search" }
      expect(response).to have_http_status(:ok)
      users = response.parsed_body["users"]
      expect(users).to eq([{ "id" => target.id, "name" => "Kitty Searchable", "username" => target.username }])
    end

    it "returns nothing for a too-short or wildcard search, and caps the results" do
      create_list(:user, 15, :regular_user, name: "Capped Person")
      content_sign_in_as(:admin)
      ["", "c", "%%", "%%%"].each do |term|
        get populate_kit_users_project_kits_path, params: { search: term }
        expect(response.parsed_body["users"]).to eq([]), term.inspect
      end
      get populate_kit_users_project_kits_path, params: { search: "capped" }
      expect(response.parsed_body["users"].size).to eq(10)
    end

    it "sends a non-admin user away without a listing" do
      create(:user, :regular_user, name: "Kitty Searchable")
      content_sign_in_as(:regular)
      get populate_kit_users_project_kits_path, params: { search: "kitty search" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("You don't have access to that page.")
    end

    it "bounces a guest to login" do
      get populate_kit_users_project_kits_path, params: { search: "a" }
      expect(response.location).to include("/login")
    end
  end
end
