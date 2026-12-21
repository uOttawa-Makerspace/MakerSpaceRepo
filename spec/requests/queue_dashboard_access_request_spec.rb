# frozen_string_literal: true

require "rails_helper"

# The queue dashboard (Mission Control Jobs, mounted at /solid_queue) sits behind the admin area's sign-in check:
# its controllers inherit AdminAreaController, and the dashboard's own HTTP basic password is turned off.
RSpec.describe "Queue dashboard access", type: :request, mutant_expression: "AdminAreaController*" do
  it "sends a guest to the login page, back to the dashboard afterwards" do
    get "/solid_queue"

    expect(response).to redirect_to("/login?back_to=%2Fsolid_queue%2F")
    expect(response.headers).not_to have_key("WWW-Authenticate")
  end

  it "sends a regular user to the home page" do
    sign_in_as(:regular)
    get "/solid_queue"

    expect(response).to redirect_to("/")
  end

  it "sends staff to the home page" do
    sign_in_as(:staff)
    get "/solid_queue"

    expect(response).to redirect_to("/")
  end

  it "lets an admin in without asking for a separate password" do
    # The queue tables live in the queue database, which the test environment does not connect to; build them in the
    # example's transaction (Postgres rolls the DDL back with it).
    ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") }
    sign_in_as(:admin)
    get "/solid_queue"
    follow_redirect! while response.redirect? && response.location.include?("/solid_queue")

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Queues")
    expect(response.headers).not_to have_key("WWW-Authenticate")
  end

  it "refuses staff on the dashboard's inner pages too" do
    sign_in_as(:staff)
    get "/solid_queue/jobs/1"

    expect(response).to redirect_to("/")
  end

  describe "a staff member's retry or discard of a failed job" do
    # The queue tables are built in the example's transaction, as above.
    before { ActiveRecord::Migration.suppress_messages { load Rails.root.join("db/queue_schema.rb") } }

    let(:application_id) { MissionControl::Jobs.applications.first.id }
    let!(:failed_job) do
      arguments = { "job_class" => "CardTapJob", "job_id" => "abc-123", "queue_name" => "default", "arguments" => [],
                    "executions" => 1 }
      id = SolidQueue::Job.insert_all!([{ class_name: "CardTapJob", queue_name: "default", active_job_id: "abc-123",
                                          arguments: arguments }]).first["id"]
      SolidQueue::FailedExecution.create!(job_id: id, error: { exception_class: "RuntimeError", message: "boom" })
      SolidQueue::Job.find(id)
    end

    %w[discard retry].each do |action|
      it "refuses the #{action} and keeps the job failed" do
        sign_in_as(:staff)

        post "/solid_queue/applications/#{application_id}/jobs/#{failed_job.active_job_id}/#{action}"

        expect(response).to redirect_to("/")
        expect(SolidQueue::Job.where(id: failed_job.id)).to exist
        expect(SolidQueue::FailedExecution.where(job_id: failed_job.id)).to exist
        expect(SolidQueue::ReadyExecution.where(job_id: failed_job.id)).not_to exist
      end
    end

    it "lets an admin discard it (the same request, so the refusal above is the staff check)" do
      sign_in_as(:admin)

      post "/solid_queue/applications/#{application_id}/jobs/#{failed_job.active_job_id}/discard"

      expect(SolidQueue::Job.where(id: failed_job.id)).not_to exist
    end
  end

  describe "admin area navigation" do
    it "links admins to the background jobs dashboard" do
      sign_in_as(:admin)
      get admin_users_path

      expect(response.body).to include(%(href="/solid_queue">Background jobs</a>))
    end

    it "shows the link in French to an admin browsing in French" do
      sign_in_as(:admin)
      get admin_users_path(locale: "fr")

      expect(response.body).to include(%(href="/solid_queue">Tâches en arrière-plan</a>))
    end

    it "leaves the link out for staff on the admin-area pages they may open" do
      sign_in_as(:staff)
      get assign_locker_locker_rentals_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Admin <strong>Area</strong>")
      expect(response.body).not_to include(%(href="/solid_queue"))
    end
  end

  it "turns the dashboard's own HTTP basic password off" do
    expect(MissionControl::Jobs.http_basic_auth_enabled).to be(false)
    expect(MissionControl::Jobs::ApplicationController.ancestors).to include(AdminAreaController)
  end
end
