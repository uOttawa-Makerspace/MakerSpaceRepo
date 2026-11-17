# frozen_string_literal: true

require "rails_helper"

# The wizard's service step for a task already on a custom service: the custom choice of that service's group starts
# out selected with its name, the other groups' name fields start empty, and choosing a custom option keeps that
# group's own name while clearing the others. The groups mirror the 3D Print groups: PLA (listed services plus a
# custom option) and Other (custom only).
RSpec.describe "Job order wizard, custom service", type: :system do
  let(:owner) { create(:user, :regular_user) }
  let(:print_type) { JobType.find_or_create_by!(name: "3D Print") { |t| t.description = "Submit a file to be 3D Printed" } }
  let!(:pla) { create(:job_service_group, job_type: print_type, name: "PLA", text_field: :option) }
  let!(:other) { create(:job_service_group, job_type: print_type, name: "Other", text_field: :true) }
  let!(:pla_white) { create(:job_service, job_service_group: pla, name: "PLA white") }
  let(:order) { make_job_order!(owner: owner) }
  let!(:task) do
    custom = JobService.create!(name: "Wood fill", user_created: true, job_service_group: other)
    order.job_tasks.create!(title: "Task #1", job_type: print_type).tap { |t| t.update_column(:job_service_id, custom.id) }
  end

  before { seed_job_statuses! }

  def open_group(name)
    click_button name
    expect(page).to have_css(".accordion-collapse.show", count: 1)
  end

  it "starts with the task's own custom service selected and named, and other groups' names empty" do
    log_in_as(owner, to: edit_job_order_job_task_path(order, task, step: 2))

    expect(page).to have_checked_field("custom_service_radio_#{other.id}", visible: :all)
    expect(page).to have_unchecked_field("custom_service_radio_#{pla.id}", visible: :all)
    expect(page).to have_field("job_service_name_#{other.id}", with: "Wood fill", visible: :all)
    expect(page).to have_field("job_service_name_#{pla.id}", with: "", visible: :all)
    expect(page).to have_css(".accordion-button.fw-bold", text: "Other")
  end

  it "keeps the chosen group's custom name and clears the other group's" do
    log_in_as(owner, to: edit_job_order_job_task_path(order, task, step: 2))

    open_group "PLA"
    choose "PLA white"
    open_group "Other"
    choose "custom_service_radio_#{other.id}"
    expect(page).to have_field("job_service_name_#{other.id}", with: "Wood fill")

    open_group "PLA"
    fill_in "job_service_name_#{pla.id}", with: "Silk PLA"
    choose "custom_service_radio_#{pla.id}"
    expect(page).to have_field("job_service_name_#{pla.id}", with: "Silk PLA")
    expect(page).to have_field("job_service_name_#{other.id}", with: "", visible: :all)
    expect(page).to have_css(".accordion-button.fw-bold", text: "PLA")
  end
end
