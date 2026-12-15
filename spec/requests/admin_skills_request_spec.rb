# frozen_string_literal: true

require "rails_helper"

# Admin::SkillsController: the admin-only list, new, create, edit, rename and
# delete pages for skill types, with their English and French messages.
RSpec.describe "Admin skill types", type: :request, mutant_expression: "Admin::SkillsController*" do
  include SpacesSpecHelpers

  let!(:skill) { create(:skill, name: "machining") }
  let(:fr) { { locale: "fr" } }

  def page_text = Nokogiri::HTML(response.body).text.squish

  shared_examples "an admin-only action" do
    { guest: true, regular: false, staff: false }.each do |role, guest|
      it "sends a #{role} away and changes nothing" do
        sign_in_as(role)

        expect { perform }.not_to(change { Skill.order(:id).pluck(:id, :name) })
        expect_admin_area_bounce(guest:)
      end
    end
  end

  describe "the list", mutant_expression: ["Admin::SkillsController#index", "Admin::SkillsController*"] do
    def perform = get(admin_skills_path)

    it_behaves_like "an admin-only action"

    context "as an admin" do
      before do
        sign_in_as(:admin)
        create(:skill, name: "Welding")
      end

      it "lists every skill type with a link to edit it" do
        perform

        expect(response).to have_http_status(:ok)
        expect(page_text).to include("Admin's Skill Manager", "machining", "Welding")
        doc = Nokogiri::HTML(response.body)
        expect(doc.css("table a").pluck("href"))
          .to contain_exactly(edit_admin_skill_path(skill), edit_admin_skill_path(Skill.find_by!(name: "Welding")))
      end

      it "has a form that sends the new name as skill[name] to create" do
        perform

        form = Nokogiri::HTML(response.body).at_css("form[action='#{admin_skills_path}']")
        expect(form.at_css("input[type=text]")["name"]).to eq("skill[name]")
      end

      it "shows the list in French" do
        get admin_skills_path(fr)

        expect(page_text).to include("Gestion des types de compétences", "machining", "Welding")
      end
    end
  end

  describe "the new page", mutant_expression: ["Admin::SkillsController#new", "Admin::SkillsController*"] do
    def perform = get(new_admin_skill_path)

    it_behaves_like "an admin-only action"

    it "shows an empty form that posts to the list" do
      sign_in_as(:admin)
      perform

      expect(response).to have_http_status(:ok)
      expect(page_text).to include("New Skill Type")
      form = Nokogiri::HTML(response.body).at_css("form#new_skill")
      expect(form["action"]).to eq(admin_skills_path)
      expect(form.at_css("input[name='skill[name]']")["value"]).to be_nil
    end

    it "shows the form in French" do
      sign_in_as(:admin)
      get new_admin_skill_path(fr)

      expect(page_text).to include("Nouveau type de compétence")
    end
  end

  describe "creating", mutant_expression: ["Admin::SkillsController#create", "Admin::SkillsController*"] do
    def perform = post(admin_skills_path, params: { skill: { name: "Welding" } })

    it_behaves_like "an admin-only action"

    context "as an admin" do
      before { sign_in_as(:admin) }

      it "adds the skill type and says so" do
        expect { perform }.to change(Skill, :count).by(1)

        expect(Skill.order(:id).last.name).to eq("Welding")
        expect(response).to redirect_to(admin_skills_path)
        expect(flash[:notice]).to eq("Skill added successfully!")
        expect(flash[:alert]).to be_nil
      end

      it "says so in French" do
        post admin_skills_path(fr), params: { skill: { name: "Welding" } }

        expect(flash[:notice]).to eq("Le type de compétence a été ajouté!")
      end

      it "refuses a blank name, says why and adds nothing" do
        expect { post admin_skills_path, params: { skill: { name: "  " } } }.not_to change(Skill, :count)

        expect(response).to redirect_to(admin_skills_path)
        expect(flash[:alert]).to eq("The skill type was not created. Name This field is required.")
        expect(flash[:notice]).to be_nil
      end

      it "refuses a blank name in French" do
        post admin_skills_path(fr), params: { skill: { name: "" } }

        expect(flash[:alert]).to start_with("Le type de compétence n'a pas été ajouté. ")
      end

      it "refuses a request without the skill fields and adds nothing" do
        expect { post admin_skills_path, params: { name: "Welding" } }.not_to change(Skill, :count)

        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("The form is missing required information (skill). Reload the page and try again.")
      end
    end
  end

  describe "the edit page", mutant_expression: ["Admin::SkillsController#edit", "Admin::SkillsController*"] do
    def perform = get(edit_admin_skill_path(skill))

    it_behaves_like "an admin-only action"

    context "as an admin" do
      before { sign_in_as(:admin) }

      it "shows the skill type's name in a form that renames it" do
        perform

        expect(response).to have_http_status(:ok)
        expect(page_text).to include("Editing Machining")
        form = Nokogiri::HTML(response.body).at_css("form.edit_skill")
        expect(form["action"]).to eq(admin_skill_path(skill))
        expect(form.at_css("input[name='skill[name]']")["value"]).to eq("machining")
      end

      it "shows the page in French" do
        get edit_admin_skill_path(skill, fr)

        expect(page_text).to include("Modification de Machining")
      end

      it "answers not found for a skill type that does not exist" do
        get edit_admin_skill_path(id: Skill.maximum(:id) + 1)

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe "renaming", mutant_expression: ["Admin::SkillsController#update", "Admin::SkillsController*"] do
    def perform = patch(admin_skill_path(skill), params: { skill: { name: "Milling" } })

    it_behaves_like "an admin-only action"

    context "as an admin" do
      before { sign_in_as(:admin) }

      it "renames the skill type and says so" do
        other = create(:skill, name: "Welding")

        perform

        expect(skill.reload.name).to eq("Milling")
        expect(other.reload.name).to eq("Welding")
        expect(response).to redirect_to(admin_skills_path)
        expect(flash[:notice]).to eq("Skill renamed successfully")
        expect(flash[:alert]).to be_nil
      end

      it "says so in French" do
        patch admin_skill_path(skill, fr), params: { skill: { name: "Milling" } }

        expect(flash[:notice]).to eq("Le type de compétence a été renommé")
      end

      it "refuses a blank name, says why and keeps the old one" do
        patch admin_skill_path(skill), params: { skill: { name: " " } }

        expect(skill.reload.name).to eq("machining")
        expect(response).to redirect_to(admin_skills_path)
        expect(flash[:alert]).to eq("The skill type was not renamed. Name This field is required.")
        expect(flash[:notice]).to be_nil
      end

      it "refuses a blank name in French" do
        patch admin_skill_path(skill, fr), params: { skill: { name: "" } }

        expect(skill.reload.name).to eq("machining")
        expect(flash[:alert]).to start_with("Le type de compétence n'a pas été renommé. ")
      end

      it "refuses a request without the skill fields and keeps the old name" do
        patch admin_skill_path(skill), params: { name: "Milling" }

        expect(skill.reload.name).to eq("machining")
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq("The form is missing required information (skill). Reload the page and try again.")
      end

      it "answers a JSON request without the skill fields with bad request" do
        patch admin_skill_path(skill), params: { title: "Milling" }, as: :json

        expect(skill.reload.name).to eq("machining")
        expect(response).to have_http_status(:bad_request)
        expect(response.parsed_body["error"]).to include("(skill)")
      end

      it "answers not found for a skill type that does not exist" do
        expect { patch admin_skill_path(id: Skill.maximum(:id) + 1), params: { skill: { name: "Milling" } } }
          .not_to change(Skill.where(name: "Milling"), :count)

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe "deleting", mutant_expression: ["Admin::SkillsController#destroy", "Admin::SkillsController*"] do
    def perform = delete(admin_skill_path(skill))

    it_behaves_like "an admin-only action"

    { guest: true, regular: false, staff: false }.each do |role, guest|
      it "sends a #{role} away and keeps the skill type and its trainings" do
        training = create(:training, skill:)
        unused = create(:skill, name: "Welding")
        sign_in_as(role)

        delete admin_skill_path(unused)
        expect_admin_area_bounce(guest:)
        perform
        expect_admin_area_bounce(guest:)

        expect(Skill.where(id: [skill.id, unused.id]).count).to eq(2)
        expect(training.reload.skill_id).to eq(skill.id)
      end
    end

    context "as an admin" do
      before { sign_in_as(:admin) }

      it "deletes the skill type and says so" do
        other = create(:skill, name: "Welding")

        perform

        expect(Skill.where(id: skill.id)).not_to exist
        expect(Skill.where(id: other.id)).to exist
        expect(response).to redirect_to(admin_skills_path)
        expect(flash[:notice]).to eq("Skill Deleted successfully")
        expect(flash[:alert]).to be_nil
      end

      it "deletes a skill type that no training uses, leaving other skill types' trainings alone" do
        other = create(:skill, name: "Welding")
        training = create(:training, skill: other)

        expect { perform }.to change(Skill, :count).by(-1)

        expect(Skill.where(id: skill.id)).not_to exist
        expect(training.reload.skill_id).to eq(other.id)
        expect(flash[:notice]).to eq("Skill Deleted successfully")
      end

      it "refuses to delete a skill type that trainings use, and says why" do
        training = create(:training, skill:)

        expect { perform }.not_to change(Skill, :count)

        expect(training.reload.skill_id).to eq(skill.id)
        expect(response).to redirect_to(admin_skills_path)
        expect(flash[:notice]).to be_nil
        expect(flash[:alert]).to eq(
          "The skill type was not deleted. This skill type can't be deleted while trainings use it. " \
          "Move them to another skill type first."
        )
      end

      it "says why in French" do
        create(:training, skill:)

        delete admin_skill_path(skill, fr)

        expect(Skill.where(id: skill.id)).to exist
        expect(flash[:alert]).to eq(
          "Le type de compétence n'a pas été supprimé. Ce type de compétence ne peut pas être supprimé tant que " \
          "des formations l'utilisent. Déplacez-les d'abord vers un autre type de compétence."
        )
      end

      it "says so in French" do
        delete admin_skill_path(skill, fr)

        expect(flash[:notice]).to eq("Le type de compétence a été supprimé")
      end

      it "answers not found for a skill type that does not exist" do
        expect { delete admin_skill_path(id: Skill.maximum(:id) + 1) }.not_to change(Skill, :count)

        expect(response).to have_http_status(:not_found)
      end
    end
  end
end
