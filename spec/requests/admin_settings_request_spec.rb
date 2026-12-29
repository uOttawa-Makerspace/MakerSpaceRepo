# frozen_string_literal: true

require "rails_helper"

# Chunk 17: Admin::SettingsController (< AdminAreaController, ensure_admin:
# a guest goes to the login page, anyone else who is not an admin is redirected to "/" with NO flash). Every action
# is a mutation of a lookup table (category/area/equipment options, courses,
# card readers, canned job-order messages, featured repositories).
RSpec.describe "Admin settings", type: :request, mutant_expression: "Admin::SettingsController*" do
  let(:all_calls) do
    {
      index: -> { get admin_settings_path },
      add_category: -> { post add_category_admin_settings_path, params: { category_option: { name: "Robots" } } },
      add_area: -> { post add_area_admin_settings_path, params: { area_option: { name: "Basement" } } },
      add_equipment: -> { post add_equipment_admin_settings_path, params: { equipment_option: { name: "Laser" } } },
      add_course: -> { post add_course_admin_settings_path, params: { name: "ENG1000" } },
      remove_course: -> { delete remove_course_admin_settings_path, params: { id: course.id } },
      rename_course: -> { patch rename_course_admin_settings_path, params: { id: course.id, name: "Renamed" } },
      remove_category: -> { post remove_category_admin_settings_path, params: { remove_category: category.id } },
      remove_area: -> { post remove_area_admin_settings_path, params: { remove_area: area.id } },
      remove_equipment: -> { post remove_equipment_admin_settings_path, params: { remove_equipment: equipment.id } },
      remove_pi: -> { post remove_pi_admin_settings_path, params: { remove_pi: reader.id } },
      rename_equipment: -> { post rename_equipment_admin_settings_path, params: { rename_equipment: equipment.id, equipment_option: { name: "X" } } },
      processed: -> { patch update_job_order_processed_admin_settings_path, params: { job_order_message: { message: "hacked" } } },
      print_failed: -> { patch update_print_failed_message_admin_settings_path, params: { job_order_message: { message: "hacked" } } },
      pin: -> { patch pin_unpin_repository_admin_settings_path, params: { repository_id: repo.id } }
    }
  end

  let!(:course) { CourseName.create!(name: "ENG0001") }
  let!(:category) { CategoryOption.create!(name: "Drones") }
  let!(:area) { AreaOption.create!(name: "Attic") }
  let!(:equipment) { EquipmentOption.create!(name: "Mill") }
  let!(:reader) { PiReader.create!(pi_mac_address: "aa:bb:cc:dd:ee:ff", pi_location: "Door") }
  let!(:processed_msg) { JobOrderMessage.create!(name: "processed", message: "Done") }
  let!(:repo) { create(:repository) }

  def snapshot
    [CourseName.pluck(:name), CategoryOption.pluck(:name), AreaOption.pluck(:name), EquipmentOption.pluck(:name),
     PiReader.count, JobOrderMessage.pluck(:name, :message).sort, repo.reload.featured]
  end

  describe "authorization" do
    it "bounces guest (to login), regular user and staff (to root) on every action, changing nothing" do
      before = snapshot
      %i[guest regular staff].each do |role|
        sign_in_as(role)
        all_calls.each do |name, call|
          instance_exec(&call)
          expect_admin_area_bounce(guest: role == :guest)
        end
        post logout_path
      end
      expect(snapshot).to eq(before)
    end

    it "renders the settings page for an admin" do
      sign_in_as(:admin)
      get admin_settings_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Drones", "Attic", "Mill")
    end

    it "has no submit_pi route" do
      expect { Rails.application.routes.recognize_path("/admin/settings/submit_pi", method: :post) }
        .to raise_error(ActionController::RoutingError)
    end
  end

  describe "as an admin" do
    before { sign_in_as(:admin) }

    it "adds and removes a category option" do
      expect { instance_exec(&all_calls[:add_category]) }.to change(CategoryOption, :count).by(1)
      expect(response).to redirect_to(admin_settings_path)
      expect(flash[:notice]).to eq("Category added successfully!")
      expect { instance_exec(&all_calls[:remove_category]) }.to change(CategoryOption, :count).by(-1)
      expect(flash[:notice]).to eq("Category removed successfully!")
    end

    it "rejects a blank category/area/equipment name with an alert" do
      post add_category_admin_settings_path, params: { category_option: { name: "" } }
      expect(flash[:alert]).to eq("Invalid category name.")
      post add_area_admin_settings_path, params: { area_option: { name: "" } }
      expect(flash[:alert]).to eq("Invalid area name.")
      post add_equipment_admin_settings_path, params: { equipment_option: { name: "" } }
      expect(flash[:alert]).to eq("Invalid equipment name.")
      expect(CategoryOption.count).to eq(1)
    end

    it "answers with the missing-parameter message when the wrapper param is missing" do
      {
        add_category_admin_settings_path => "category_option",
        add_area_admin_settings_path => "area_option",
        add_equipment_admin_settings_path => "equipment_option"
      }.each do |path, param|
        expect { post path }.not_to change { [CategoryOption.count, AreaOption.count, EquipmentOption.count] }
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("errors.generic.parameter_missing", param: param))
      end
    end

    it "adds and removes an area option" do
      expect { instance_exec(&all_calls[:add_area]) }.to change(AreaOption, :count).by(1)
      expect(flash[:notice]).to eq("Area added successfully!")
      expect { instance_exec(&all_calls[:remove_area]) }.to change(AreaOption, :count).by(-1)
    end

    it "adds, renames and removes equipment options" do
      expect { instance_exec(&all_calls[:add_equipment]) }.to change(EquipmentOption, :count).by(1)
      post rename_equipment_admin_settings_path, params: { rename_equipment: equipment.id, equipment_option: { name: "Lathe" } }
      expect(flash[:notice]).to eq("Equipment renamed successfully!")
      expect(equipment.reload.name).to eq("Lathe")
      post rename_equipment_admin_settings_path, params: { rename_equipment: "", equipment_option: { name: "Lathe" } }
      expect(flash[:alert]).to eq("Please select a piece of equipment.")
      expect { instance_exec(&all_calls[:remove_equipment]) }.to change(EquipmentOption, :count).by(-1)
    end

    it "asks for a selection when no option id was submitted" do
      expect { post remove_category_admin_settings_path }.not_to change(CategoryOption, :count)
      expect(flash[:alert]).to eq("Please select a category.")
      expect(flash[:notice]).to be_nil
      post remove_category_admin_settings_path, params: { remove_category: "" }
      expect(flash[:alert]).to eq("Please select a category.")
      post remove_equipment_admin_settings_path
      expect(flash[:alert]).to eq("Please select a piece of equipment.")
    end

    it "renames only an existing equipment option and refuses a blank name" do
      post rename_equipment_admin_settings_path, params: { equipment_option: { name: "Lathe" } }
      expect(flash[:alert]).to eq("Please select a piece of equipment.")
      expect(flash[:notice]).to be_nil
      post rename_equipment_admin_settings_path, params: { rename_equipment: 0, equipment_option: { name: "Lathe" } }
      expect(flash[:alert]).to eq("Please select a piece of equipment.")
      expect(flash[:notice]).to be_nil
      post rename_equipment_admin_settings_path, params: { rename_equipment: equipment.id, equipment_option: { name: "" } }
      expect(flash[:alert]).to eq("Invalid equipment name.")
      expect(equipment.reload.name).to eq("Mill")
      post rename_equipment_admin_settings_path, params: { rename_equipment: equipment.id, equipment_option: { name: "Lathe" } }
      expect(flash[:notice]).to eq("Equipment renamed successfully!")
      expect(equipment.reload.name).to eq("Lathe")
    end

    it "refuses to add or rename to an equipment name that is already stored, in English or French" do
      other = EquipmentOption.create!(name: "Lathe")
      expect do
        post add_equipment_admin_settings_path, params: { equipment_option: { name: "Mill" } }
      end.not_to change(EquipmentOption, :count)
      expect(flash[:alert]).to eq("The equipment was not added. Name has already been taken")
      expect(flash[:notice]).to be_nil
      post rename_equipment_admin_settings_path, params: { rename_equipment: other.id, equipment_option: { name: "Mill" } }
      expect(flash[:alert]).to eq("The equipment was not renamed. Name has already been taken")
      expect(other.reload.name).to eq("Lathe")
      post rename_equipment_admin_settings_path, params: { locale: "fr", rename_equipment: other.id, equipment_option: { name: "Mill" } }
      expect(flash[:alert]).to start_with("L'équipement n'a pas été renommé.")
      expect { post add_equipment_admin_settings_path, params: { equipment_option: { name: "mill" } } }
        .to change(EquipmentOption, :count).by(1)
      expect(EquipmentOption.where(name: "Mill").pluck(:id)).to eq([equipment.id])
    end

    it "asks for a selection when the id to remove does not exist" do
      post remove_area_admin_settings_path, params: { remove_area: 0 }
      expect(flash[:alert]).to eq("Please select an area.")
      expect(flash[:notice]).to be_nil
      post remove_equipment_admin_settings_path, params: { remove_equipment: 0 }
      expect(flash[:alert]).to eq("Please select a piece of equipment.")
    end

    it "keeps a category option that projects still use and says so" do
      create(:category, category_option: category)
      expect { instance_exec(&all_calls[:remove_category]) }.not_to change(CategoryOption, :count)
      expect(response).to redirect_to(admin_settings_path)
      expect(flash[:alert]).to eq(I18n.t("errors.admin.settings.category_in_use"))
      expect(flash[:notice]).to be_nil
    end

    it "removes a card reader" do
      expect { instance_exec(&all_calls[:remove_pi]) }.to change(PiReader, :count).by(-1)
      expect(flash[:notice]).to eq("Card reader removed successfully!")
      post remove_pi_admin_settings_path, params: { remove_pi: "" }
      expect(flash[:alert]).to eq("Please select a card reader.")
    end

    it "adds, renames and removes courses" do
      expect { instance_exec(&all_calls[:add_course]) }.to change(CourseName, :count).by(1)
      expect(flash[:notice]).to eq("Course added successfully!")
      post add_course_admin_settings_path, params: { name: "ENG1000" }
      expect(flash[:alert]).to eq("The course was not added. Name has already been taken")
      instance_exec(&all_calls[:rename_course])
      expect(course.reload.name).to eq("Renamed")
      expect(flash[:notice]).to eq("Course updated successfully")
      patch rename_course_admin_settings_path, params: { id: course.id, name: "" }
      expect(flash[:alert]).to start_with("The course was not renamed. ")
      expect { instance_exec(&all_calls[:remove_course]) }.to change(CourseName, :count).by(-1)
      expect(flash[:notice]).to eq("Course removed successfully")
    end

    it "asks for a course when the rename or remove form is sent without one, in English and French" do
      [["en", "Please select a course."], ["fr", "Veuillez choisir un cours."]].each do |locale, message|
        [
          -> { patch rename_course_admin_settings_path, params: { id: "", name: "Renamed", locale: locale } },
          -> { delete remove_course_admin_settings_path, params: { id: "", locale: locale } }
        ].each do |send_form|
          expect(&send_form).not_to(change { CourseName.order(:id).pluck(:name) })
          expect(response).to redirect_to(admin_settings_path)
          expect(flash[:alert]).to eq(message)
        end
      end
    end

    it "404s for an unknown course id" do
      delete remove_course_admin_settings_path, params: { id: 0 }
      expect(response).to have_http_status(:not_found)
    end

    it "updates the canned job-order messages" do
      patch update_job_order_processed_admin_settings_path, params: { job_order_message: { message: "All good" } }
      expect(processed_msg.reload.message).to eq("All good")
      expect(flash[:notice]).to eq("Message updated successfully!")
      patch update_job_order_processed_admin_settings_path, params: { job_order_message: { message: "" } }
      expect(flash[:alert]).to eq("The message was not updated. Message This field is required.")
      patch update_job_order_processed_admin_settings_path
      expect(flash[:alert]).to eq("Please enter a message.")

      patch update_print_failed_message_admin_settings_path, params: { job_order_message: { message: "Oops" } }
      expect(JobOrderMessage.print_failed.message).to eq("Oops")
      expect(flash[:notice]).to eq("Message updated successfully!")
    end

    it "answers 500 when the 'processed' message row does not exist" do
      processed_msg.destroy
      patch update_job_order_processed_admin_settings_path, params: { job_order_message: { message: "x" } }
      expect(response).to have_http_status(:internal_server_error)
    end

    it "toggles featured on a repository and redirects back" do
      patch pin_unpin_repository_admin_settings_path, params: { repository_id: repo.id },
                                                      headers: { "HTTP_REFERER" => "http://www.example.com/x" }
      expect(response).to redirect_to("http://www.example.com/x")
      expect(repo.reload.featured).to be(true)
      expect(flash[:notice]).to eq("Successfully Featured repository")
      patch pin_unpin_repository_admin_settings_path, params: { repository_id: repo.id }
      expect(repo.reload.featured).to be(false)
      expect(response).to redirect_to(root_path)
      expect(flash[:notice]).to eq("Successfully Unfeatured repository")
    end

    it "redirects with the exception message when repository_id is missing, 500 when unknown" do
      patch pin_unpin_repository_admin_settings_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to match(/repository_id/)
      patch pin_unpin_repository_admin_settings_path, params: { repository_id: 0 }
      expect(response).to have_http_status(:internal_server_error)
    end
  end
end
