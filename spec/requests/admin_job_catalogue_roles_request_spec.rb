# frozen_string_literal: true

require "rails_helper"

# The job catalogue (types, service groups, services, options) sets job-order prices. Every write is admin-only;
# everyone else is bounced and no row changes.
RSpec.describe "Admin job catalogue writes by role", type: :request,
                                                     mutant_expression: [
                                                       "Admin::JobTypesController*",
                                                       "Admin::JobServiceGroupsController*",
                                                       "Admin::JobServicesController*",
                                                       "Admin::JobOptionsController*",
                                                     ] do
  include SpacesSpecHelpers

  let!(:job_type) { create(:job_type) }
  let!(:group) { create(:job_service_group, job_type: job_type) }
  let!(:service) { create(:job_service, job_service_group: group) }
  let!(:option) { create(:job_option) }

  let(:calls) do
    {
      create_job_type: -> { post admin_job_types_path, params: { job_type: { name: "Nope", service_fee: 1 } } },
      update_job_type: -> { patch admin_job_type_path(job_type), params: { job_type: { name: "Nope" } } },
      create_group: -> { post admin_job_service_groups_path, params: { job_service_group: group_params } },
      update_group: -> { patch admin_job_service_group_path(group), params: { job_service_group: { name: "Nope" } } },
      destroy_group: -> { delete admin_job_service_group_path(group) },
      create_service: -> { post admin_job_services_path, params: { job_service: service_params } },
      update_service: -> { patch admin_job_service_path(service), params: { job_service: { name: "Nope" } } },
      destroy_service: -> { delete admin_job_service_path(service) },
      create_option: -> { post admin_job_options_path, params: { job_option: { name: "Nope", fee: 1 } } },
      update_option: -> { patch admin_job_option_path(option), params: { job_option: { name: "Nope", fee: 99 } } },
      destroy_option: -> { delete admin_job_option_path(option) }
    }
  end

  # A group an admin could create, so an unchanged catalogue shows the role was refused, not the group.
  def group_params
    { name: "Nope", job_type_id: job_type.id }
  end

  def service_params
    { name: "Nope", internal_price: 1, external_price: 1, job_service_group_id: group.id }
  end

  def catalogue_state
    [JobType, JobServiceGroup, JobService, JobOption].map { |model| model.order(:id).map(&:attributes) }
  end

  def sign_in_volunteer
    user = create(:user, :regular_user)
    create(:program, :volunteer_program, user: user)
    log_in!(user)
  end

  it "lets an admin make the same group write" do
    sign_in_as(:admin)
    expect { instance_exec(&calls[:create_group]) }.to change(JobServiceGroup, :count).by(1)
  end

  %i[guest regular volunteer staff].each do |role|
    it "bounces #{role} from every write without changes" do
      role == :volunteer ? sign_in_volunteer : sign_in_as(role)

      calls.each do |name, call|
        before_state = catalogue_state
        instance_exec(&call)
        if role == :guest
          expect_admin_area_bounce(guest: true)
        else
          expect(response).to redirect_to("/"), "#{name} as #{role}: #{response.status}"
        end
        expect(catalogue_state).to eq(before_state), name.to_s
      end
    end
  end
end
