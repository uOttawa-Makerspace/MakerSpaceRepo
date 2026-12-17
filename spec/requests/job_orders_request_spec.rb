# frozen_string_literal: true

require "rails_helper"

# Characterization spec for JobOrdersController (chunk 6 "JobOrders").
#
# Pins the CURRENT observable behavior of the 587-line god controller so a
# later refactor can prove no change. Everything below reflects the app as it
# runs today (Rails 8.1, devcontainer); behaviour is pinned as it is.
#
# Notes on the environment:
# * The test database has no reference data, while JobStatus resolves its
#   constants ONCE at boot (JobStatus.rb does find_by at class-body time).
#   Each example that exercises the status machine seeds the migration-shipped
#   reference rows and repoints the boot-time constants at them
#   (spec/support/job_orders_spec_helpers.rb) — mirroring how any deployed
#   environment looks (the rows exist there).
# * Authentication is a custom session; request specs use the real login POST
#   (the shipped sign_in_via_session shim infinite-loops in type: :request —
#   see spec/support/auth_helpers.rb; precedent sub_space_booking_request_spec).
# * Rails 8.1 maps `config.action_dispatch.show_exceptions = false` to
#   "resilient": raised app errors are reported and turned into a 500 (with a
#   debug page body, which we pin) instead of re-raising in the test.
# * `pay` renders a link from
#   JobOrder#checkout_link (a Shopify draft-order invoice URL); the examples
#   stub the Shopify GraphQL client boundary (`stub_shopify_admin!`, see
#   spec/support/shop_spec_helpers.rb), never the model.
# * Mail is pinned by DELIVERED outcome (`perform_enqueued_jobs` +
#   `ActionMailer::Base.deliveries`: recipient + subject), never by enqueue
#   mechanism.
RSpec.describe "JobOrders (HTTP contract)", type: :request, mutant_expression: "JobOrdersController*" do
  include FailingMailServer

  let(:owner) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }
  let(:admin) { create(:user, :admin) }
  let(:other) { create(:user, :regular_user) }

  before do
    seed_job_statuses!
    seed_job_order_message!
    ActionMailer::Base.deliveries.clear
  end

  # ------------------------------------------------------------- helpers

  def order_with_task!(owner:, status_key: :draft, title: "Task #1")
    make_job_order!(owner: owner, status_key: status_key).tap do |order|
      order.job_tasks.create!(title: title)
    end
  end

  def advance_to!(order, status_key)
    row = JobStatus.find_by!(name: JobOrderSpecHelpers::JOB_STATUS_NAMES.fetch(status_key))
    order.job_order_statuses.create!(job_status: row, user: owner)
    order
  end

  def status_names(order)
    order.reload.job_order_statuses.order(:id).map { |s| s.job_status&.name }
  end

  def http_login!(user)
    post login_authentication_path,
         params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
  end

  # ------------------------------------------------------- auth gates

  # The guest gate (`ApplicationController#signed_in`) always redirects to
  # /login?back_to=<fullpath> WITHOUT any flash message (no alert is set).
  describe "auth gates" do
    it "redirects guests on index to the login page with a back_to target (no flash)" do
      get job_orders_path
      expect(response).to redirect_to(login_path(back_to: "/job_orders"))
      expect(flash[:alert]).to be_nil
    end

    it "redirects guests on show" do
      order = order_with_task!(owner: owner)
      get job_order_path(order)
      expect(response)
        .to redirect_to(login_path(back_to: "/job_orders/#{order.id}"))
    end

    it "redirects guests on new" do
      get new_job_orders_path
      expect(response).to redirect_to(login_path(back_to: "/job_orders/new"))
    end

    it "redirects guests on admin and settings" do
      get admin_job_orders_path
      expect(response).to redirect_to(login_path(back_to: "/job_orders/admin"))
      get settings_job_orders_path
      expect(response).to redirect_to(login_path(back_to: "/job_orders/settings"))
    end

    it "redirects guests on the staff-only status transitions" do
      order = order_with_task!(owner: owner)
      patch job_order_start_processing_path(order), params: { start_processing: "true" }
      expect(response)
        .to redirect_to(login_path)
    end
  end

  # ------------------------------------------------------- GET index

  describe "GET /job_orders (index)", mutant_expression: "JobOrdersController#index" do
    it "renders My Job Orders and, for a regular user, no admin link" do
      http_login!(owner)
      get job_orders_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("job_orders.public_page.my_job_orders"))
      expect(response.body).to include(I18n.t("job_orders.public_page.create_a_new_job_order"))
      expect(response.body).not_to include(I18n.t("job_orders.public_page.admin_page"))
    end

    it "splits draft orders (partly created) from submitted ones" do
      draft = order_with_task!(owner: owner, status_key: :draft)
      empty_draft = make_job_order!(owner: owner, status_key: :draft)
      submitted = order_with_task!(owner: owner, status_key: :staff_approval)

      http_login!(owner)
      get job_orders_path
      expect(response).to have_http_status(:ok)
      # The i18n copy contains an apostrophe which ERB HTML-escapes, so
      # pinning the raw translation string would never match the body.
      expect(response.body).to include("have been partly created")
      # A draft with tasks renders an "Order #N" continuation link...
      expect(response.body).to include("Order ##{draft.id}")
      # ...a draft without tasks gets NO link (its id appears nowhere)...
      expect(response.body).not_to include("Order ##{empty_draft.id}")
      # ...and submitted orders render as plain table rows.
      expect(response.body).to include("<td>#{submitted.id}</td>")
    end

    it "shows the Admin Page affordance for staff" do
      http_login!(staff)
      get job_orders_path
      expect(response.body).to include(I18n.t("job_orders.public_page.admin_page"))
    end
  end

  # ------------------------------------------------------- GET show

  describe "GET /job_orders/:id (show)", mutant_expression: "JobOrdersController#show" do
    it "renders the Job Order heading for the owner" do
      order = order_with_task!(owner: owner)
      http_login!(owner)
      get job_order_path(order)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Job Order ##{order.id}")
      expect(response.body).to include(owner.name)
      expect(response.body).to include("Task #1")
    end

    it "marks the owner's unread chat messages as read" do
      order = order_with_task!(owner: owner)
      ChatMessage.create!(job_order: order, sender: staff, message: "quote stuff")
      unread = order.chat_messages.first
      expect(unread.is_read).to be(false)

      http_login!(owner)
      get job_order_path(order)
      expect(response).to have_http_status(:ok)
      expect(unread.reload.is_read).to be(true)
    end

    it "does NOT mark messages read for non-owner viewers (staff)" do
      order = order_with_task!(owner: owner)
      ChatMessage.create!(job_order: order, sender: staff, message: "hi")
      seed_job_types!
      order.job_tasks.first.update!(job_type: JobType.find_by!(name: "3D Print"))
      http_login!(staff)
      get job_order_path(order)
      expect(response).to have_http_status(:ok)
      expect(order.chat_messages.first.reload.is_read).to be(false)
    end

    # show is limited to the owner, staff and admin
    it "refuses another regular user (no_permission redirect, no owner email)" do
      order = order_with_task!(owner: owner)
      http_login!(other)
      get job_order_path(order)
      expect(response).to redirect_to(new_job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.no_permission"))
      expect(response.body).not_to include(owner.email)
    end

    it "renders the order, with the owner's email, to staff and admin" do
      order = order_with_task!(owner: owner)
      seed_job_types!
      order.job_tasks.first.update!(job_type: JobType.find_by!(name: "3D Print"))
      [staff, admin].each do |viewer|
        http_login!(viewer)
        get job_order_path(order)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(owner.email)
      end
    end

    it "shows the action-required notice to an owner under USER_APPROVAL" do
      order = order_with_task!(owner: owner)
      advance_to!(order, :user_approval)
      http_login!(owner)
      get job_order_path(order)
      expect(response).to have_http_status(:ok)
      expect(flash[:notice])
        .to eq(I18n.t("job_orders.alerts.action_required_scroll_to_timeline"))
    end

    it "alerts when tasks are missing required information" do
      order = make_job_order!(owner: owner, status_key: :staff_approval)
      order.job_tasks.create!(title: "Task #1")
      http_login!(owner)
      get job_order_path(order)
      expect(response).to have_http_status(:ok)
      expect(flash[:alert])
        .to eq("#{I18n.t('job_orders.alerts.missing_info')} Task #1")
    end

    it "reads the service groups of many tasks in one query when looking for missing information" do
      order = make_job_order!(owner: owner, status_key: :staff_approval)
      3.times do |i|
        type = create(:job_type)
        create(:job_service_group, job_type: type)
        order.job_tasks.create!(title: "Task ##{i + 1}", job_type: type)
      end
      http_login!(owner)
      tables = Hash.new(0)
      subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
        %w[job_service_groups].each { |t| tables[t] += 1 if payload[:sql].match?(/FROM "#{t}"/) }
      end
      begin
        get job_order_path(order)
      ensure
        ActiveSupport::Notifications.unsubscribe(subscriber)
      end

      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to eq("#{I18n.t('job_orders.alerts.missing_info')} Task #1, Task #2, Task #3")
      expect(tables["job_service_groups"]).to eq(1)
    end

    it "shows a draft order with no tasks without the Submit for Approval button" do
      order = make_job_order!(owner: owner, status_key: :draft)
      http_login!(owner)
      get job_order_path(order)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("Submit for Approval")
    end

    it "shows the Submit for Approval button for a complete draft order" do
      order = order_with_task!(owner: owner)
      seed_job_types!
      complete_type = JobType.all.find { |type| type.job_service_groups.none? }
      order.job_tasks.first.update!(job_type: complete_type)
      http_login!(owner)
      get job_order_path(order)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Submit for Approval")
    end

    it "words the Submit for Approval button and its confirm text in the request's language" do
      order = order_with_task!(owner: owner)
      seed_job_types!
      order.job_tasks.first.update!(job_type: JobType.all.find { |type| type.job_service_groups.none? })
      http_login!(owner)
      get job_order_path(order, locale: "fr")
      expect(response.body).to include(I18n.t("job_orders.order.submit_for_approval", locale: :fr))
      expect(response.body).to include(ERB::Util.html_escape(I18n.t("job_orders.order.submit_for_approval_confirm", locale: :fr)))
      expect(response.body).not_to include("Submit for Approval")
    end

    it "redirects to the order list with a not-found message for a missing or deleted order" do
      order = order_with_task!(owner: owner)
      http_login!(owner)

      get job_order_path(id: 999_999_999)
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.job_order_not_found"))

      order.update!(is_deleted: true)
      get job_order_path(order)
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.job_order_not_found"))
    end

    it "says so in French when the locale is French" do
      http_login!(owner)
      get job_order_path(id: 999_999_999, locale: "fr")
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.job_order_not_found", locale: :fr))
    end

    describe "task loading" do
      def add_complete_task!(order, title)
        group = create(:job_service_group)
        service = create(:job_service, job_service_group: group)
        option = create(:job_option)
        task = order.job_tasks.create!(title: title, job_type: group.job_type, job_service: service)
        task.job_task_options.create!(job_option: option)
        task
      end

      def show_queries(order)
        queries = []
        counter = lambda do |*, payload|
          queries << payload[:sql] if payload[:sql].match?(/FROM "(job_types|job_services|job_task_options)"|COUNT\(\*\) FROM "job_tasks"/)
        end
        ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { get job_order_path(order) }
        queries
      end

      it "lists the tasks oldest first with their type and service" do
        order = make_job_order!(owner: owner, status_key: :draft)
        second = add_complete_task!(order, "Second task")
        first = add_complete_task!(order, "First task")
        first.update!(created_at: 2.days.ago)
        http_login!(owner)

        get job_order_path(order)

        expect(response.body.index("First task")).to be < response.body.index("Second task")
        expect(response.body).to include(first.job_type.name, first.job_service.name, second.job_service.job_service_group.name)
      end

      it "runs the same number of type, service, option and count queries however many tasks the order has" do
        order = make_job_order!(owner: owner, status_key: :draft)
        add_complete_task!(order, "Task 1")
        http_login!(owner)
        show_queries(order) # warm up the schema cache
        one_task = show_queries(order).size

        3.times { |i| add_complete_task!(order, "More #{i}") }

        expect(show_queries(order).size).to eq(one_task)
      end
    end
  end

  # ------------------------------------------------------- POST create

  describe "POST /job_orders (create)", mutant_expression: ["JobOrdersController#create", "JobOrdersController#new"] do
    before do
      # The Design-Services flow resolves JobType by name (seeded by the
      # migration data in any deployed DB).
      seed_job_types!
      http_login!(owner)
    end

    it "creates a Draft order + first task and redirects to the wizard step 1" do
      post job_orders_path, params: { job_order: { job_type_id: nil }, redirect_step: "1" }

      order = JobOrder.order(:id).last
      expect(response).to redirect_to(
        edit_job_order_job_task_path(order, order.job_tasks.first, step: 1)
      )
      expect(order.user).to eq(owner)
      expect(order.job_order_statuses.order(:id).map { |s| s.job_status&.name }).to eq(["Draft"])
      expect(order.job_order_statuses.last.user).to eq(owner)
      expect(order.job_tasks.first.title).to eq("Task #1")
      expect(order.job_tasks.first.job_type).to be_nil
    end

    it "forces the Design Services job type when redirect_step=2" do
      post job_orders_path, params: { job_order: { job_type_id: nil }, redirect_step: "2" }

      order = JobOrder.order(:id).last
      task = order.job_tasks.first
      expect(response).to redirect_to(edit_job_order_job_task_path(order, task, step: 1))
      expect(task.job_type.name).to eq("Design Services")
    end

    it "shows the creation failure on the rendered page only, not on the next page" do
      post job_orders_path, params: { job_order: { user_files: [FilesTestHelper.mp4] }, redirect_step: "1" }
      expect(response.body).to include(I18n.t("errors.job_orders.create_failed"))

      get new_job_orders_path
      expect(response.body).not_to include(I18n.t("errors.job_orders.create_failed"))
    end

    it "creates the order with no job type when redirect_step is missing" do
      expect do
        post job_orders_path, params: { job_order: { job_type_id: nil } }
      end.to change(JobOrder, :count).by(1).and change(JobTask, :count).by(1)

      order = JobOrder.order(:id).last
      expect(response).to redirect_to(edit_job_order_job_task_path(order, order.job_tasks.first, step: 1))
      expect(order.job_tasks.first.job_type).to be_nil
    end

    it "creates the order with no job type when redirect_step is not a number" do
      expect do
        post job_orders_path, params: { job_order: { job_type_id: nil }, redirect_step: "abc" }
      end.to change(JobOrder, :count).by(1)

      expect(JobOrder.order(:id).last.job_tasks.first.job_type).to be_nil
    end

    it "still creates one order and one task with an unknown redirect_step" do
      expect do
        post job_orders_path, params: { job_order: { job_type_id: nil }, redirect_step: "99" }
      end.to change(JobOrder, :count).by(1).and change(JobTask, :count).by(1)
      expect(JobOrder.order(:id).last.job_tasks.first.job_type).to be_nil
    end

    it "redirects to root with the missing-field message when job_order param is absent" do
      post job_orders_path, params: { other: "x" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert])
        .to eq("The form is missing required information (job_order). Reload the page and try again.")
    end

    it "POST /job_orders/new is wired to #new in the routes (renders the choice page, does not create)" do
      post new_job_orders_path, params: { job_order: { job_type_id: nil }, redirect_step: "1" }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("job_orders.new.title"))
      expect(JobOrder.count).to eq(0)
    end
  end

  # ------------------------------------------------------- GET new

  describe "GET /job_orders/new", mutant_expression: ["JobOrdersController#new", "JobOrdersController#create"] do
    it "renders the two entry cards and the hidden redirect_step fields" do
      http_login!(owner)
      seed_job_types!
      get new_job_orders_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("job_orders.new.ready_to_make.title"))
      expect(response.body).to include(I18n.t("job_orders.new.need_design_help.title"))
      expect(response.body).to include('name="job_order[job_type_id]"')
      expect(response.body).to include('name="redirect_step"')
    end

    it "submits each entry card with a plain submit button and no inline script handler" do
      http_login!(owner)
      seed_job_types!
      get new_job_orders_path
      page = Nokogiri::HTML(response.body)
      expect(page.css("form button[type=submit]").size).to be >= 2
      expect(page.css("[onclick]")).to be_empty
    end

    it "shows the Ready to Make card with its type when the type exists" do
      http_login!(owner)
      seed_job_types!
      JobType.create!(name: JobType::READY_TO_MAKE, description: "r")
      get new_job_orders_path
      expect(response.body).to include(I18n.t("job_orders.new.ready_to_make.title"))
      expect(response.body).to include(%(value="#{JobType.ready_to_make.id}"))
    end

    it "still shows the Ready to Make card when the type is missing, and starts an order with no job type" do
      http_login!(owner)
      seed_job_statuses!
      seed_job_types!
      get new_job_orders_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("job_orders.new.ready_to_make.title"))
      expect(response.body).to include('name="redirect_step" id="redirect_step" value="1"')
      expect(response.body).to include('name="redirect_step" id="redirect_step" value="2"')

      expect do
        post job_orders_path, params: { job_order: { job_type_id: "" }, redirect_step: 1 }
      end.to change(JobOrder, :count).by(1)
      order = JobOrder.order(:id).last
      expect(order.job_type).to be_nil
      expect(order.job_tasks.sole.job_type).to be_nil
      expect(response).to redirect_to(edit_job_order_job_task_path(order, order.job_tasks.sole, step: 1))
    end
  end

  # ------------------------------------------------------- GET landing

  describe "GET /job_orders/landing", mutant_expression: "JobOrdersController#landing" do
    it "is reachable without sign-in and keeps the global nav" do
      get landing_job_orders_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("job_orders.header"))
      expect(response.body).to include(I18n.t("job_orders.request_button"))
      expect(response.body).to include(I18n.t("job_orders.view_orders_button"))
      expect(response.body).to include('<nav class="navbar')
      expect(response.body).to include("Sign In | Register")
    end
  end

  # ------------------------------------------------------- DELETE destroy

  describe "DELETE /job_orders/:id (destroy)", mutant_expression: "JobOrdersController#destroy" do
    it "soft-deletes (is_deleted = true), redirects to the client index with a flash" do
      order = order_with_task!(owner: owner)
      http_login!(owner)
      delete job_order_path(order)
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:notice]).to eq(I18n.t("job_orders.alerts.deleted"))
      expect(order.reload.is_deleted).to be(true)
      expect(JobOrder.where(id: order.id, is_deleted: false)).to be_empty
    end

    it "words the flash in the visitor's language" do
      order = order_with_task!(owner: owner)
      http_login!(owner)
      delete job_order_path(order, locale: "fr")
      expect(flash[:notice]).to eq(I18n.t("job_orders.alerts.deleted", locale: :fr))
      expect(flash[:notice]).not_to eq(I18n.t("job_orders.alerts.deleted", locale: :en))
    end

    it "asks for the delete confirmation in the visitor's language on the order page" do
      order = order_with_task!(owner: owner)
      http_login!(owner)
      get job_order_path(order, locale: "fr")
      expect(response.body).to include(CGI.escapeHTML(I18n.t("job_orders.are_you_sure_you_want_to_delete", locale: :fr)))
    end

    it "sends the admin back to the admin index" do
      order = order_with_task!(owner: owner)
      http_login!(admin)
      delete job_order_path(order)
      expect(response).to redirect_to(admin_job_orders_path)
      expect(order.reload.is_deleted).to be(true)
    end

    it "blocks non-owners with the no_permission flash and redirect (soft delete prevented)" do
      order = order_with_task!(owner: owner)
      http_login!(other)
      delete job_order_path(order)
      expect(response).to redirect_to(new_job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.no_permission"))
      expect(order.reload.is_deleted).to be(false)
    end
  end

  # ------------------------------------------------------- PATCH user_approval

  describe "PATCH /job_orders/:id/user_approval", mutant_expression: "JobOrdersController#user_approval" do
    it "moves USER_APPROVAL → WAITING_PROCESSED, notifies staff and confirms to the customer by mail, redirects (HTML)" do
      order = order_with_task!(owner: owner)
      advance_to!(order, :user_approval)
      http_login!(owner)
      expect do
        patch job_order_user_approval_path(order), params: { approved: "true" }
      end.to change { ActionMailer::Base.deliveries.size }.by(2)

      expect(response).to redirect_to(job_order_path(order))
      expect(status_names(order))
        .to eq(["Draft", "Waiting for User Approval", "Waiting to be Processed"])
      staff_mail, customer_mail = ActionMailer::Base.deliveries.last(2)
      expect(staff_mail.subject).to eq("A user has approved a Job Order")
      expect(staff_mail.to).to eq(["makerspace@uottawa.ca"])
      expect(customer_mail.to).to eq([owner.email])
      expect(customer_mail.subject).to include("Your approval of job order ##{order.id} is recorded")
    end

    it "APPROVED=false records the DECLINED status, notifies staff and confirms to the customer" do
      order = order_with_task!(owner: owner)
      advance_to!(order, :user_approval)
      http_login!(owner)
      expect do
        patch job_order_user_approval_path(order), params: { approved: "false" }
      end.to change { ActionMailer::Base.deliveries.size }.by(2)

      expect(status_names(order)).to include("Declined")
      expect(status_names(order)).not_to include("Waiting to be Processed")
      staff_mail, customer_mail = ActionMailer::Base.deliveries.last(2)
      expect(staff_mail.to).to eq(["makerspace@uottawa.ca"])
      expect(staff_mail.subject).to eq("A user has declined a Job Order")
      expect(customer_mail.to).to eq([owner.email])
      expect(customer_mail.subject).to include("Your decline of job order ##{order.id} is recorded")
    end

    it "sends nothing when the transition is refused" do
      order = order_with_task!(owner: owner) # Draft
      http_login!(owner)
      expect do
        patch job_order_user_approval_path(order), params: { approved: "false" }
      end.not_to(change { ActionMailer::Base.deliveries.size })
    end

    it "alerts and does nothing for a non-matching current state" do
      order = order_with_task!(owner: owner) # Draft
      http_login!(owner)
      expect do
        patch job_order_user_approval_path(order), params: { approved: "true" }
      end.not_to change(JobOrderStatus, :count)
      expect(response).to redirect_to(job_order_path(order))
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.status_change.wrong_state"))
    end

    context "when a decision mail cannot be sent" do
      let(:order) do
        order_with_task!(owner: owner).tap { |o| advance_to!(o, :user_approval) }
      end

      before do
        http_login!(owner)
        allow(Rails.error).to receive(:report)
      end

      def decision_alert
        I18n.t("job_orders.alerts.decision_saved_email_failed", reference: response.request.request_id.first(8))
      end

      def expect_reported(operation)
        expect(Rails.error).to have_received(:report).with(
          an_instance_of(Errno::ECONNREFUSED),
          hash_including(handled: true, context: hash_including(job_order_id: order.id, operation: operation))
        )
      end

      it "keeps a decline, still confirms to the customer and tells them when the staff mail fails" do
        allow(JobOrderMailer).to receive(:send_job_user_declined).and_raise(Errno::ECONNREFUSED)
        patch job_order_user_approval_path(order), params: { approved: "false" }

        expect(response).to redirect_to(job_order_path(order))
        expect(order.reload.latest_status.job_status).to eq(JobStatus.declined)
        expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[owner.email]])
        expect(flash[:alert]).to eq(decision_alert)
        expect_reported("staff decline email")
      end

      it "keeps an approval and still tells staff when the customer confirmation fails" do
        allow(JobOrderMailer).to receive(:send_job_decision_confirmation).and_raise(Errno::ECONNREFUSED)
        patch job_order_user_approval_path(order), params: { approved: "true" }

        expect(response).to redirect_to(job_order_path(order))
        expect(order.reload.latest_status.job_status).to eq(JobStatus.waiting_processed)
        expect(ActionMailer::Base.deliveries.map(&:to)).to eq([["makerspace@uottawa.ca"]])
        expect(flash[:alert]).to eq(decision_alert)
        expect_reported("decision confirmation email")
      end

      it "reports each failed mail under its own operation when both fail" do
        allow(JobOrderMailer).to receive(:send_job_user_approval).and_raise(Errno::ECONNREFUSED)
        allow(JobOrderMailer).to receive(:send_job_decision_confirmation).and_raise(Errno::ECONNREFUSED)
        patch job_order_user_approval_path(order), params: { approved: "true" }

        expect(order.reload.latest_status.job_status).to eq(JobStatus.waiting_processed)
        expect_reported("staff approval email")
        expect_reported("decision confirmation email")
      end

      it "shows no alert when both mails are sent" do
        patch job_order_user_approval_path(order), params: { approved: "true" }
        expect(flash[:alert]).to be_nil
      end
    end

    it "answers format.js on row actions with a redirect to the order page, as for html" do
      order = order_with_task!(owner: owner)
      advance_to!(order, :user_approval)
      http_login!(owner)
      patch job_order_user_approval_path(order),
            params: { approved: "true" },
            headers: { "ACCEPT" => "text/javascript" }

      expect(response).to redirect_to(job_order_path(order))
      expect(order.reload.latest_status.job_status).to eq(JobStatus.waiting_processed)
    end
  end

  # ------------------------------------------------------- PATCH quote

  describe "PATCH /job_orders/:id/quote", mutant_expression: "JobOrdersController#quote" do
    let(:order) { order_with_task!(owner: owner, status_key: :staff_approval) }

    def quote_params(order, task)
      {
        approved: "true",
        "job_task_quote_price_#{task.id}" => "124.5",
        "task_#{task.id}_service_qty" => "2",
        "task_#{task.id}_service_price" => "3",
        job_order: { staff_comments: "use the big printer" },
        user_comments: "I will add supports myself"
      }
    end

    it "requires staff/admin (a regular user is bounced to root)" do
      http_login!(owner)
      patch_quote order, quote_params(order, order.job_tasks.first)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("errors.generic.no_access"))
    end

    context "as staff" do
      before { http_login!(staff) }

      it "saves task quote, staff comments, chat message, sets USER_APPROVAL and emails the quote" do
        task = order.job_tasks.first
        expect do
          perform_enqueued_jobs { patch_quote order, quote_params(order, task) }
        end.to change { ActionMailer::Base.deliveries.size }.by(2)

        expect(response).to redirect_to(job_order_path(order))
        expect(flash[:notice])
          .to eq(I18n.t("job_orders.alerts.updated_job_status_to_x",
                        status: "Waiting for User Approval"))

        expect(task.reload.job_task_quote.price).to eq(124.5)
        expect(task.reload.job_task_quote.service_quantity).to eq(2)
        expect(task.reload.job_task_quote.service_price).to eq(3)
        expect(order.reload.staff_comments).to eq("use the big printer")
        expect(order.reload.chat_messages.last.message).to eq("I will add supports myself")
        expect(order.reload.chat_messages.last.sender).to eq(staff)
        expect(status_names(order))
          .to eq(["Waiting for Staff Approval", "Waiting for User Approval"])
        expect(order.job_order_statuses.last.user).to eq(staff)

        mail = ActionMailer::Base.deliveries.find { |m| m.subject.start_with?("Votre commande") }
        expect(mail.subject)
          .to eq("Votre commande ##{order.id} a été approuvée // Your job order ##{order.id} has been approved")
        expect(mail.to).to eq([order.user.email])
        expect(mail.bcc).to eq(["uottawa.makerepo@gmail.com"])
        expect(mail.reply_to).to eq(["makerspace@uottawa.ca"])
        # The mailer embeds a signed magic-approval token for the order
        expect(mail.body.encoded).to include("user_magic_approval?token=")
      end

      it "switches to the re-approved wording after a second quote submission" do
        task = order.job_tasks.first
        perform_enqueued_jobs do
          patch_quote order, quote_params(order, task)
          patch_quote order, quote_params(order, task)
        end

        second = ActionMailer::Base.deliveries.last
        expect(second.subject)
          .to eq("Votre commande ##{order.id} a été réapprouvée // Your job order ##{order.id} has been re-approved")
      end

      it "attaches staff files and prefixes stored filenames with the order id" do
        task = order.job_tasks.first
        patch_quote order, quote_params(order, task).merge(
          "task_#{task.id}_staff_files" => [FilesTestHelper.stl]
        )
        task.reload
        expect(task.staff_files.count).to eq(1)
        expect(task.staff_files.first.filename.to_s)
          .to eq("#{order.id}_#{FilesTestHelper.stl_name}")
      end

      it "replaces job quote line items from submitted params" do
        order.job_quote_line_items.create!(description: "old", price: 1)
        task = order.job_tasks.first
        patch_quote order, quote_params(order, task).merge(
          job_quote_line_items: {
            "0" => { description: "Expedited SLA resin", price: "12.5" },
            "1" => { description: "", price: "" }
          }
        )
        expect(order.reload.job_quote_line_items.pluck(:description, :price))
          .to contain_exactly(["Expedited SLA resin", BigDecimal("12.5")])
      end

      it "declines: sets DECLINED, emails the user, no USER_APPROVAL status" do
        task = order.job_tasks.first
        expect do
          patch_quote order, quote_params(order, task).merge(approved: "false")
        end.to change { ActionMailer::Base.deliveries.size }.by(1)

        expect(status_names(order)).to end_with("Declined")
        expect(ActionMailer::Base.deliveries.last.subject)
          .to eq("Your job ##{order.id} has been declined")
        expect(ActionMailer::Base.deliveries.last.to).to eq([order.user.email])
        expect(flash[:notice])
          .to eq(I18n.t("job_orders.alerts.updated_job_status_to_x", status: "Declined"))
      end

      it "keeps the decline, tells staff the email was not sent, and reports the error when the mail fails" do
        task = order.job_tasks.first
        allow(JobOrderMailer).to receive(:send_job_declined).and_raise(Errno::ECONNREFUSED)
        allow(Rails.error).to receive(:report)

        patch_quote order, quote_params(order, task).merge(approved: "false")

        expect(response).to redirect_to(job_order_path(order.id))
        expect(status_names(order.reload)).to end_with("Declined")
        expect(flash[:alert]).to eq(
          I18n.t("job_orders.alerts.decline_recorded_email_failed", reference: response.request.request_id.first(8))
        )
        expect(Rails.error).to have_received(:report).with(
          an_instance_of(Errno::ECONNREFUSED),
          hash_including(handled: true, context: hash_including(job_order_id: order.id, operation: "decline email"))
        )
      end

      it "blank approved just flashes the error and renders nothing (204)" do
        task = order.job_tasks.first
        patch_quote order, quote_params(order, task).merge(approved: "")
        expect(response.status).to eq(204)
        expect(response.body).to be_blank
        expect(flash[:alert]).to eq(I18n.t("errors.job_orders.quote_choice_missing"))
        expect(status_names(order)).to eq(["Waiting for Staff Approval"])
      end

      it "an approved value other than true or false redirects back with the error and changes nothing" do
        task = order.job_tasks.first
        expect do
          patch_quote order, quote_params(order, task).merge(approved: "maybe")
        end.not_to(change { ActionMailer::Base.deliveries.size })
        expect(response).to redirect_to(job_order_path(order))
        expect(flash[:alert]).to eq(I18n.t("errors.job_orders.quote_choice_missing"))
        expect(flash[:notice]).to be_nil
        expect(status_names(order)).to eq(["Waiting for Staff Approval"])
        expect(task.reload.job_task_quote&.price).not_to eq(124.5)
        expect(order.reload.chat_messages).to be_empty
      end
    end
  end

  # ------------------------------------------------------- PATCH comments

  describe "PATCH /job_orders/:id/comments", mutant_expression: "JobOrdersController#comments" do
    it "lets staff persist comment fields and redirects with a notice" do
      order = order_with_task!(owner: owner)
      http_login!(staff)
      patch job_order_comments_path(order),
            params: { job_order: { staff_comments: "annotated on the staff panel" } }

      expect(response).to redirect_to(job_order_path(order))
      expect(flash[:notice]).to eq(I18n.t("job_orders.alerts.updated_successfully"))
      expect(order.reload.staff_comments).to eq("annotated on the staff panel")
    end

    it "bounces regular users (the staff gate) to root" do
      order = order_with_task!(owner: owner)
      http_login!(owner)
      patch job_order_comments_path(order),
            params: { job_order: { staff_comments: "sneaky" } }
      expect(response).to redirect_to(root_path)
      expect(order.reload.staff_comments).not_to eq("sneaky")
    end
  end

  # ------------------------------------------------------- Staff transitions

  # Each PATCH transition seeds the order at `from` (single status row — the
  # row history starts there; no implicit "Draft" entry exists).
  transitions = {
    start_processing: {
      ok_param: "start_processing",
      from: :waiting_processed, final: :being_processed,
      chain: ["Waiting to be Processed", "Currently being Processed"]
    },
    paid: {
      ok_param: "paid",
      from: :completed, final: :paid,
      chain: ["Completed (Waiting for Payment)", "Paid (Waiting for Pick-Up)"]
    },
    picked_up: {
      ok_param: "picked_up",
      from: :paid, final: :picked_up,
      chain: ["Paid (Waiting for Pick-Up)", "Picked-Up"]
    },
    # `processed` is not in the controller's own list of simple transitions (it
    # also branches on price and mail), but it shares the guard rails. A priced
    # order is prepared so the zero-price auto-pay branch stays out of the way.
    processed: {
      ok_param: "completed",
      from: :being_processed, final: :completed,
      chain: ["Currently being Processed", "Completed (Waiting for Payment)"],
      prepare: ->(order) { order.job_tasks.first.build_job_task_quote(price: 10).save! }
    }
  }.freeze

  transitions.each do |action, flow|
    describe "PATCH /job_orders/:id/#{action}", mutant_expression: "JobOrdersController##{action}" do
      it "rejects guests with the login?back_to redirect" do
        order = order_with_task!(owner: owner)
        patch send("job_order_#{action}_path", order),
              params: { flow.fetch(:ok_param) => "true" }
        expect(response)
          .to redirect_to(login_path)
      end

      it "rejects regular users to root with the no-access message" do
        order = order_with_task!(owner: owner)
        http_login!(owner)
        patch send("job_order_#{action}_path", order),
              params: { flow.fetch(:ok_param) => "true" }
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("errors.generic.no_access"))
      end

      context "as staff" do
        before { http_login!(staff) }

        it "advances when the current status allows it" do
          order = order_with_task!(owner: owner, status_key: flow.fetch(:from))
          flow[:prepare]&.call(order)
          patch send("job_order_#{action}_path", order),
                params: { flow.fetch(:ok_param) => "true" }

          expect(response).to redirect_to(job_order_path(order))
          expect(flash[:notice])
            .to eq(I18n.t("job_orders.alerts.updated_job_status_to_x",
                          status: JobOrderSpecHelpers::JOB_STATUS_NAMES.fetch(flow.fetch(:final))))
          expect(status_names(order)).to eq(flow.fetch(:chain))
        end

        it "records nothing when the param is false (and flashes the update error)" do
          order = order_with_task!(owner: owner, status_key: flow.fetch(:from))
          patch send("job_order_#{action}_path", order),
                params: { flow.fetch(:ok_param) => "false" }

          expect(status_names(order)).to eq([JobOrderSpecHelpers::JOB_STATUS_NAMES.fetch(flow.fetch(:from))])
          expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.status_change.not_requested"))
        end

        it "says the order is not in a state that allows the change when the status is unexpected" do
          order = order_with_task!(owner: owner, status_key: :draft)
          expect do
            patch send("job_order_#{action}_path", order),
                  params: { flow.fetch(:ok_param) => "true" }
          end.not_to change(JobOrderStatus, :count)
          expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.status_change.wrong_state"))
        end
      end
    end
  end

  describe "PATCH /job_orders/:id/paid mail", mutant_expression: "JobOrdersController#paid" do
    before { http_login!(staff) }

    it "sends the ready-for-pickup mail to the owner once, and not again when marked paid twice" do
      order = order_with_task!(owner: owner, status_key: :completed)
      perform_enqueued_jobs { 2.times { patch job_order_paid_path(order), params: { paid: "true" } } }

      expect(status_names(order).count("Paid (Waiting for Pick-Up)")).to eq(1)
      expect(ActionMailer::Base.deliveries.size).to eq(1)
      mail = ActionMailer::Base.deliveries.last
      expect(mail.subject).to eq("Your Job Order ##{order.id} is now ready for pickup")
      expect(mail.to).to eq([owner.email])
    end

    it "shows the success page for an order marked paid when the mail server refuses the mail" do
      order = order_with_task!(owner: owner, status_key: :completed)
      with_failing_mail_server { patch job_order_paid_path(order), params: { paid: "true" } }

      expect(response).to redirect_to(job_order_path(order))
      expect(status_names(order)).to end_with("Paid (Waiting for Pick-Up)")
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries.map { |m| [m.to, m.subject] })
        .to eq([[[owner.email], "Your Job Order ##{order.id} is now ready for pickup"]])
    end

    it "sends nothing when the order is not completed" do
      order = order_with_task!(owner: owner, status_key: :being_processed)
      patch job_order_paid_path(order), params: { paid: "true" }
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "sends nothing more when a zero-total order was already paid by the processed step" do
      order = order_with_task!(owner: owner, status_key: :being_processed)
      order.job_tasks.first.build_job_task_quote(price: 0).save!
      patch job_order_processed_path(order), params: { completed: "true" }
      patch job_order_paid_path(order), params: { paid: "true" }
      expect(ActionMailer::Base.deliveries.size).to eq(1)
    end
  end

  describe "PATCH /job_orders/:id/processed special predicates", mutant_expression: "JobOrdersController#processed" do
    before { http_login!(staff) }

    it "auto-pays (Paid status + payment_succeeded mail) when total_price is 0" do
      order = order_with_task!(owner: owner, status_key: :being_processed)
      order.job_tasks.first.build_job_task_quote(price: 0).save!
      expect(order.total_price).to eq(0)

      patch job_order_processed_path(order), params: { completed: "true" }
      expect(response).to redirect_to(job_order_path(order))
      expect(status_names(order)).to eq(
        ["Currently being Processed", "Completed (Waiting for Payment)",
         "Paid (Waiting for Pick-Up)"]
      )
      expect(ActionMailer::Base.deliveries.size).to eq(1)
      mail = ActionMailer::Base.deliveries.last
      expect(mail.subject).to eq("Your Job Order ##{order.id} is now ready for pickup")
      expect(mail.to).to eq([owner.email])
    end

    it "emails the completion message when send_email=true (a priced order skips the auto-pay branch)" do
      order = order_with_task!(owner: owner, status_key: :being_processed)
      order.job_tasks.first.build_job_task_quote(price: 10).save!

      patch job_order_processed_path(order),
            params: { completed: "true", send_email: "true", message: "<p>Your part is done.</p>" }
      expect(response).to redirect_to(job_order_path(order))
      expect(status_names(order)).to end_with("Completed (Waiting for Payment)")
      expect(ActionMailer::Base.deliveries.size).to eq(1)
      expect(ActionMailer::Base.deliveries.last.subject)
        .to eq("Your Job Order ##{order.id} has been completed")
      expect(ActionMailer::Base.deliveries.last.to).to eq([owner.email])
      expect(ActionMailer::Base.deliveries.last.body.encoded).to include("Your part is done.")
    end

    it "creates no mail without send_email on a priced order" do
      order = order_with_task!(owner: owner, status_key: :being_processed)
      order.job_tasks.first.build_job_task_quote(price: 10).save!
      expect do
        patch job_order_processed_path(order), params: { completed: "true" }
      end.not_to(change { ActionMailer::Base.deliveries.size })
      expect(status_names(order)).to end_with("Completed (Waiting for Payment)")
    end
  end

  # ------------------------------------------------------- resend_quote_email

  # The mailer picks the first-approval ("approuvée/approved") or renewed
  # ("réapprouvée/re-approved") wording by counting the order's USER_APPROVAL
  # history rows (>1) — the `reminder` argument it receives is ignored for
  # wording purposes.
  describe "PATCH /job_orders/:id/resend_quote_email", mutant_expression: "JobOrdersController#resend_quote_email" do
    before { http_login!(staff) }

    it "records Sent a Quote Reminder and re-delivers the quote mail" do
      order = order_with_task!(owner: owner, status_key: :user_approval)
      expect do
        patch job_order_resend_quote_email_path(order)
      end.to change { ActionMailer::Base.deliveries.size }.by(1)

      expect(response).to redirect_to(job_order_path(order))
      expect(status_names(order)).to end_with("Sent a Quote Reminder")
      expect(ActionMailer::Base.deliveries.last.subject)
        .to eq("Votre commande ##{order.id} a été approuvée // Your job order ##{order.id} has been approved")
      expect(ActionMailer::Base.deliveries.last.to).to eq([order.user.email])
      # the reminder flag adds the reminder paragraph (English + French)
      expect(ActionMailer::Base.deliveries.last.body.encoded)
        .to include("This is a reminder that admins have approved a Job Order.")
    end

    it "uses the re-approved wording once the order has multiple USER_APPROVAL rows" do
      order = order_with_task!(owner: owner, status_key: :user_approval)
      advance_to!(order, :user_approval)
      expect(order.job_order_statuses.where(job_status: JobStatus.user_approval).count).to eq(2)

      patch job_order_resend_quote_email_path(order)
      expect(ActionMailer::Base.deliveries.last.subject)
        .to eq("Votre commande ##{order.id} a été réapprouvée // Your job order ##{order.id} has been re-approved")
    end

    it "sends the reminder again for an order whose last status is already Sent a Quote Reminder" do
      order = order_with_task!(owner: owner, status_key: :user_approval)
      advance_to!(order, :sent_reminder)

      expect do
        patch job_order_resend_quote_email_path(order)
      end.to change { ActionMailer::Base.deliveries.size }.by(1)

      expect(response).to redirect_to(job_order_path(order))
      expect(flash[:alert]).to be_nil
      expect(status_names(order).last(2)).to eq(["Sent a Quote Reminder", "Sent a Quote Reminder"])
      expect(ActionMailer::Base.deliveries.last.to).to eq([order.user.email])
    end
  end

  # ------------------------------------------------------- assign_staff

  describe "PATCH /job_orders/:id/assign_staff", mutant_expression: "JobOrdersController#assign_staff" do
    it "lets an admin assign a staff member and delivers the staff_assigned mail to them" do
      order = order_with_task!(owner: owner)
      http_login!(admin)
      perform_enqueued_jobs do
        patch job_order_assign_staff_path(order), params: { staff_id: staff.id }
      end

      expect(ActionMailer::Base.deliveries.size).to eq(1)
      mail = ActionMailer::Base.deliveries.last
      expect(mail.to).to eq([staff.email])
      expect(mail.subject).to eq("You've been assigned to Job Order ##{order.id}")
      expect(response).to redirect_to(job_orders_path) # redirect_back fallback
      expect(flash[:notice]).to eq("#{staff.name} has been assigned to this job order.")
      expect(order.reload.assigned_staff).to eq(staff)
    end

    it "does not email again when the same staff member is assigned again" do
      order = order_with_task!(owner: owner)
      http_login!(admin)
      perform_enqueued_jobs do
        patch job_order_assign_staff_path(order), params: { staff_id: staff.id }
        patch job_order_assign_staff_path(order), params: { staff_id: staff.id }
      end

      expect(ActionMailer::Base.deliveries.size).to eq(1)
      expect(order.reload.assigned_staff).to eq(staff)
    end

    it "does NOT email when the admin assigns themselves" do
      order = order_with_task!(owner: owner)
      http_login!(admin)
      perform_enqueued_jobs do
        patch job_order_assign_staff_path(order), params: { staff_id: admin.id }
      end
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(order.reload.assigned_staff).to eq(admin)
      expect(flash[:notice]).to eq("#{admin.name} has been assigned to this job order.")
    end

    # assign_staff is behind the staff gate (staff/admin only)
    it "refuses a regular user self-assigning (staff_id == own id)" do
      order = order_with_task!(owner: owner)
      http_login!(other)
      perform_enqueued_jobs do
        patch job_order_assign_staff_path(order), params: { staff_id: other.id }
      end
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("errors.generic.no_access"))
      expect(order.reload.assigned_staff).to be_nil
    end

    it "redirects a guest to login and assigns nobody" do
      order = order_with_task!(owner: owner)
      patch job_order_assign_staff_path(order), params: { staff_id: other.id }
      expect(response).to have_http_status(:redirect)
      expect(order.reload.assigned_staff).to be_nil
    end

    it "staff can claim a job themselves (Assign Me button path) with no mail" do
      order = order_with_task!(owner: owner)
      http_login!(staff)
      perform_enqueued_jobs do
        patch job_order_assign_staff_path(order), params: { staff_id: staff.id }
      end
      expect(order.reload.assigned_staff).to eq(staff)
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "tells a non-admin staff member that only an admin can assign someone else, and assigns nobody" do
      order = order_with_task!(owner: owner)
      http_login!(staff)
      patch job_order_assign_staff_path(order), params: { staff_id: admin.id }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("errors.job_orders.assign_not_allowed"))
      expect(order.reload.assigned_staff).to be_nil
    end

    it "says the order no longer exists for an unknown job order id" do
      http_login!(staff)
      patch job_order_assign_staff_path(job_order_id: 999_999_999),
            params: { staff_id: staff.id }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("errors.job_orders.assign_order_missing"))
    end

    it "says the order no longer exists for a soft-deleted order" do
      order = order_with_task!(owner: owner)
      order.update_column(:is_deleted, true)
      http_login!(admin)
      patch job_order_assign_staff_path(order), params: { staff_id: staff.id }
      expect(flash[:alert]).to eq(I18n.t("errors.job_orders.assign_order_missing"))
    end

    it "says the staff member does not exist for an unknown staff id and assigns nobody" do
      order = order_with_task!(owner: owner)
      http_login!(admin)
      patch job_order_assign_staff_path(order), params: { staff_id: 999_999_999 }
      expect(flash[:alert]).to eq(I18n.t("errors.job_orders.assign_staff_missing"))
      expect(order.reload.assigned_staff).to be_nil
    end

    it "gives the validation reason when the assignment cannot be saved" do
      order = order_with_task!(owner: owner)
      http_login!(admin)
      allow_any_instance_of(JobOrder).to receive(:save) do |record|
        record.errors.add(:base, "is locked")
        false
      end
      patch job_order_assign_staff_path(order), params: { staff_id: staff.id }
      expect(flash[:alert]).to eq("#{I18n.t("errors.job_orders.assign_failed")} is locked")
    end

    it "answers in French when the locale is French" do
      order = order_with_task!(owner: owner)
      http_login!(staff)
      patch job_order_assign_staff_path(order), params: { staff_id: admin.id, locale: "fr" }
      expect(flash[:alert]).to eq(I18n.t("errors.job_orders.assign_not_allowed", locale: :fr))
      expect(flash[:alert]).to include("administrateur")
    end
  end

  # ------------------------------------------------------- admin / settings

  describe "GET /job_orders/admin", mutant_expression: "JobOrdersController#admin" do
    it "lists non-draft orders for staff and keeps the drafts out (no # anchor markers)" do
      draft = make_job_order!(owner: owner, status_key: :draft)
      listed = order_with_task!(owner: owner, status_key: :staff_approval)

      http_login!(staff)
      get admin_job_orders_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("All Job Orders")
      # The admin table prints the id as a bare <td>, not "Order #N".
      expect(response.body).to include("<td>#{listed.id}</td>")
      expect(response.body).not_to include("<td>#{draft.id}</td>")
    end

    it "gives the admin one assign-staff dialog after the table, opened by each unassigned row's button for its order" do
      first = order_with_task!(owner: owner, status_key: :staff_approval)
      second = order_with_task!(owner: owner, status_key: :staff_approval)
      assigned = order_with_task!(owner: owner, status_key: :staff_approval)
      assigned.update!(assigned_staff: staff)

      http_login!(admin)
      get admin_job_orders_path
      html = Nokogiri::HTML(response.body)
      expect(html.css("table .modal")).to be_empty
      # one dialog and one staff picker however many orders are listed
      expect(html.css(".modal select.jo-staff-select").size).to eq(1)
      expect(html.css("#assignStaffModal form select#jo-staff-select-list").size).to eq(1)
      # Assign stays disabled until the dialog is opened from a row
      expect(html.at_css("#assignStaffModal form input[type=submit]")["disabled"]).to eq("disabled")
      [first, second].each do |order|
        button = html.css("tr#job-order-row-#{order.id} button[data-bs-target='#assignStaffModal']")
        expect(button.size).to eq(1)
        expect(button.first["data-assign-staff-url"]).to eq(job_order_assign_staff_path(order))
      end
      expect(html.css("tr#job-order-row-#{assigned.id} button[data-bs-target='#assignStaffModal']")).to be_empty
    end

    it "gives staff who are not admins no assign-staff dialog" do
      order_with_task!(owner: owner, status_key: :staff_approval)

      http_login!(staff)
      get admin_job_orders_path
      html = Nokogiri::HTML(response.body)
      expect(html.css("#assignStaffModal")).to be_empty
      expect(html.css("select.jo-staff-select")).to be_empty
      expect(response.body).to include("Assign Me")
    end

    it "bounces regular users to root" do
      http_login!(owner)
      get admin_job_orders_path
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("errors.generic.no_access"))
    end
  end

  describe "GET /job_orders/settings", mutant_expression: "JobOrdersController#settings" do
    it "renders the admin settings page for staff" do
      http_login!(staff)
      get settings_job_orders_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Job Orders Settings")
    end

    it "bounces regular users to root" do
      http_login!(owner)
      get settings_job_orders_path
      expect(response).to redirect_to(root_path)
    end
  end

  # ------------------------------------------------------- invoice

  describe "GET /job_orders/:id/invoice", mutant_expression: "JobOrdersController#invoice" do
    it "renders a printable (layout-free) invoice for the owner" do
      order = order_with_task!(owner: owner, status_key: :completed)
      order.job_tasks.first.build_job_task_quote(price: 42, service_price: 0, service_quantity: 0).save!
      http_login!(owner)
      get job_order_invoice_path(order)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Invoice ##{order.id}")
      expect(response.body).to include("Task #1 - Base Fee")
      expect(response.body).to match(/Total: CAD \$42\.00/)
      expect(response.body).not_to include("nav.navbar") # layout: false
    end

    it "serves staff as well" do
      order = order_with_task!(owner: owner)
      http_login!(staff)
      get job_order_invoice_path(order)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Invoice ##{order.id}")
    end

    it "redirects unrelated users to new_job_orders_path with no_permission" do
      order = order_with_task!(owner: owner)
      http_login!(other)
      get job_order_invoice_path(order)
      expect(response).to redirect_to(new_job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.no_permission"))
    end
  end

  # ------------------------------------------------------- timeline modal

  describe "GET /job_orders/:id/timeline_modal", mutant_expression: "JobOrdersController#timeline_modal" do
    # N+1 pinned
    it "renders the status history (layout: false) newest-first for staff" do
      order = order_with_task!(owner: owner)
      advance_to!(order, :staff_approval)
      http_login!(staff)
      get job_order_timeline_modal_path(order)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('id="timeline-modal-rendered"')
      expect(response.body).to match(/Waiting for Staff Approval.*?Draft/m)
      expect(response.body).not_to include("nav.navbar") # layout: false
    end

    # JobOrderStatus#user is optional (rows from before its presence validation have none)
    it "names a missing actor 'Unknown' instead of raising, on processing and sent-back rows" do
      order = order_with_task!(owner: owner)
      advance_to!(order, :being_processed)
      sent_back = order.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: owner, reason: "owner_change")
      JobOrderStatus.where(id: [sent_back.id, order.job_order_statuses.find_by!(job_status: JobStatus.being_processed).id])
                    .update_all(user_id: nil)
      http_login!(staff)
      get job_order_timeline_modal_path(order)

      expect(response).to have_http_status(:ok)
      text = Nokogiri::HTML(response.body).text.squish
      expect(text).to include("Currently being Processed (By: Unknown)")
      expect(text).to include("#{I18n.t('job_orders.status_reasons.owner_change')} (By: Unknown)")
    end

    describe "approvals and declines answered for the customer",
      mutant_expression: ["JobOrdersController#timeline_modal", "JobOrdersController#user_approval"] do
      let(:order) { order_with_task!(owner: owner).tap { |o| advance_to!(o, :user_approval) } }

      def timeline_text
        get job_order_timeline_modal_path(order)
        Nokogiri::HTML(response.body).text.squish
      end

      it "names the staff member who approved on the customer's behalf" do
        http_login!(staff)
        patch job_order_user_approval_path(order), params: { approved: "true" }

        expect(timeline_text).to include("Approved by #{staff.name} for the customer")
      end

      it "names the staff member who declined" do
        http_login!(staff)
        patch job_order_user_approval_path(order), params: { approved: "false" }

        expect(timeline_text).to include("Declined by #{staff.name}")
      end

      it "adds no name when the customer answered" do
        http_login!(owner)
        patch job_order_user_approval_path(order), params: { approved: "true" }
        http_login!(staff)

        text = timeline_text
        expect(text).to include("Waiting to be Processed")
        expect(text).not_to include("Approved by")
        expect(text).not_to match(/Waiting to be Processed \(By:/)
      end

      it "does not show the staff name to the customer on the order page" do
        http_login!(staff)
        patch job_order_user_approval_path(order), params: { approved: "true" }
        http_login!(owner)
        get job_order_path(order)

        expect(response).to have_http_status(:ok)
        expect(response.body).not_to include(staff.name)
      end

      it "renders an approval row with no recorded actor without claiming a staff member" do
        http_login!(staff)
        patch job_order_user_approval_path(order), params: { approved: "true" }
        order.job_order_statuses.find_by!(job_status: JobStatus.waiting_processed).update_columns(user_id: nil)

        text = timeline_text
        expect(text).to include("Waiting to be Processed")
        expect(text).not_to include("Approved by")
      end
    end

    # Round 2 review 9: no N+1 (runs with Bullet on): statuses and their JobStatus in one query, users only for the
    # rows that name their actor, in one query
    it "loads the history with a fixed number of queries, users only for rows that show them" do
      order = order_with_task!(owner: owner)
      %i[staff_approval user_approval waiting_processed being_processed completed].each { |k| advance_to!(order, k) }
      order.job_order_statuses.create!(job_status: JobStatus.staff_approval, user: owner, reason: "owner_change")
      http_login!(staff)
      JobStatus::STATUS_NAMES.each_key { |key| JobStatus.public_send(key) } # the per-process lookups are warm in a running app
      tables = Hash.new(0)
      subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
        %w[job_order_statuses job_statuses users].each { |t| tables[t] += 1 if payload[:sql].match?(/FROM "#{t}"/) }
      end
      begin
        get job_order_timeline_modal_path(order)
      ensure
        ActiveSupport::Notifications.unsubscribe(subscriber)
      end

      expect(response).to have_http_status(:ok)
      text = Nokogiri::HTML(response.body).text.squish
      expect(text).to include("Currently being Processed (By: #{owner.name})")
      expect(text).to include("#{I18n.t('job_orders.status_reasons.owner_change')} (By: #{owner.name})")
      expect(tables["job_order_statuses"]).to eq(1)
      expect(tables["job_statuses"]).to eq(1)
      expect(tables["users"]).to be <= 2 # the signed-in staff user, and the actors of the rows that show them
    end

    it "is staff/admin only — the owner gets bounced to root" do
      order = order_with_task!(owner: owner)
      http_login!(owner)
      get job_order_timeline_modal_path(order)
      expect(response).to redirect_to(root_path)
    end
  end

  # ------------------------------------------------------- removed dead routes

  # these routes pointed at missing templates or actions and
  # were removed. Every verb now answers 404 for every role.
  describe "removed dead routes" do
    {
      "GET quote_modal" => ->(id) { [:get, "/job_orders/#{id}/quote_modal"] },
      "GET decline_modal" => ->(id) { [:get, "/job_orders/#{id}/decline_modal"] },
      "GET comments_modal" => ->(id) { [:get, "/job_orders/#{id}/comments_modal"] },
      "GET completed_email_modal" => ->(id) { [:get, "/job_orders/#{id}/completed_email_modal"] },
      "GET steps" => ->(id) { [:get, "/job_orders/#{id}/steps"] },
      "PATCH steps" => ->(id) { [:patch, "/job_orders/#{id}/steps"] },
      "GET edit" => ->(id) { [:get, "/job_orders/#{id}/edit"] },
      "PATCH update" => ->(id) { [:patch, "/job_orders/#{id}"] },
      "PUT update" => ->(id) { [:put, "/job_orders/#{id}"] }
    }.each do |name, build|
      it "answers 404 for #{name} as staff" do
        order = order_with_task!(owner: owner)
        http_login!(staff)
        verb, path = build.call(order.id)
        public_send(verb, path, params: { job_order: { comments: "x" } })
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  # ------------------------------------------------------- magic link approval

  describe "magic-link user approval",
    mutant_expression: [
      "JobOrdersController#user_magic_approval",
      "JobOrdersController#user_magic_approval_confirmation",
    ] do
    let(:magic_order) { order_with_task!(owner: owner, status_key: :user_approval) }
    let(:token) { magic_link_token_for(magic_order) }

    describe "GET /job_orders/user_magic_approval",
      mutant_expression: [
        "JobOrdersController#user_magic_approval",
        "JobOrdersController#user_magic_approval_confirmation",
      ] do
      it "renders the guest approval page with quote total and approve/deny buttons" do
        get user_magic_approval_job_orders_path, params: { token: token }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Thank You for ordering a Job Order!")
        expect(response.body).to include("Total Quote:")
        expect(response.body).to include("Approve the Quote")
        expect(response.body).to include("Deny the Quote")
        expect(response.body).to include("user_magic_approval_confirmation")
      end

      it "rejects a valid token for an order without any status instead of raising" do
        JobOrderStatus.where(job_order_id: magic_order.id).delete_all
        get user_magic_approval_job_orders_path, params: { token: token }
        expect(response).to redirect_to(job_orders_path)
        expect(flash[:alert])
          .to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
      end

      it "rejects tampered tokens with the expired-flash redirect" do
        get user_magic_approval_job_orders_path,
            params: { token: token.sub(/.\z/, "X") }
        expect(response).to redirect_to(job_orders_path)
        expect(flash[:alert])
          .to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
      end

      it "rejects valid tokens for orders not awaiting user approval (Draft)" do
        draft = order_with_task!(owner: owner, status_key: :draft)
        get user_magic_approval_job_orders_path,
            params: { token: magic_link_token_for(draft) }
        expect(response).to redirect_to(job_orders_path)
        expect(flash[:alert])
          .to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
      end

      it "rejects valid tokens for soft-deleted orders" do
        magic_order.update!(is_deleted: true)
        get user_magic_approval_job_orders_path, params: { token: token }
        expect(response).to redirect_to(job_orders_path)
        expect(flash[:alert])
          .to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
      end

      # approval links expire after 14 days. The order and token
      # are minted NOW, before any time travel.
      it "accepts a token for 14 days and refuses it afterwards" do
        minted = token
        travel_to(13.days.from_now) do
          get user_magic_approval_job_orders_path, params: { token: minted }
          expect(response).to have_http_status(:ok)
        end
        travel_to(15.days.from_now) do
          get user_magic_approval_job_orders_path, params: { token: minted }
          expect(response).to redirect_to(job_orders_path)
          expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
        end
      end

      it "refuses an expired token on the confirmation too, changing nothing" do
        minted = token
        travel_to(15.days.from_now) do
          patch user_magic_approval_confirmation_job_orders_path, params: { token: minted, approved: "true" }
        end
        expect(response).to redirect_to(job_orders_path)
        expect(status_names(magic_order)).to eq(["Waiting for User Approval"])
      end

      it "refuses a pay token (separate purpose) and a legacy token" do
        [magic_pay_token_for(magic_order),
         Rails.application.message_verifier(:job_order_id).generate(magic_order.id)].each do |bad|
          get user_magic_approval_job_orders_path, params: { token: bad }
          expect(response).to redirect_to(job_orders_path)
          expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
          patch user_magic_approval_confirmation_job_orders_path, params: { token: bad, approved: "true" }
          expect(response).to redirect_to(job_orders_path)
        end
        expect(status_names(magic_order)).to eq(["Waiting for User Approval"])
      end

      it "refuses a token whose owner no longer matches the order" do
        minted = token
        magic_order.update_columns(user_id: create(:user, :regular_user).id)
        get user_magic_approval_job_orders_path, params: { token: minted }
        expect(response).to redirect_to(job_orders_path)
      end

      it "a link for another order does not open this one" do
        other_order = order_with_task!(owner: owner, status_key: :user_approval)
        patch user_magic_approval_confirmation_job_orders_path, params: { token: magic_link_token_for(other_order), approved: "true" }
        expect(status_names(magic_order)).to eq(["Waiting for User Approval"])
        expect(status_names(other_order)).to end_with("Waiting to be Processed")
      end

      it "a link from before a re-quote is retired when the order gets a new approval round" do
        old = token
        magic_order.job_order_statuses.create!(job_status: JobStatus.user_approval, user: owner)
        get user_magic_approval_job_orders_path, params: { token: old }
        expect(response).to redirect_to(job_orders_path)
        get user_magic_approval_job_orders_path, params: { token: magic_order.reload.approval_token }
        expect(response).to have_http_status(:ok)
      end

      it "a reminder keeps the original link working" do
        old = token
        magic_order.job_order_statuses.create!(job_status: JobStatus.sent_reminder, user: owner)
        get user_magic_approval_job_orders_path, params: { token: old }
        expect(response).to have_http_status(:ok)
      end

      it "the link is spent once the order has been approved" do
        patch user_magic_approval_confirmation_job_orders_path, params: { token: token, approved: "true" }
        get user_magic_approval_job_orders_path, params: { token: token }
        expect(response).to redirect_to(job_orders_path)
      end
    end

    describe "PATCH /job_orders/user_magic_approval_confirmation",
      mutant_expression: "JobOrdersController#user_magic_approval_confirmation" do
      it "rejects invalid tokens with the accept/deny error flash and changes nothing" do
        patch user_magic_approval_confirmation_job_orders_path,
              params: { token: "not-a-token", approved: "true" }
        expect(response).to redirect_to(job_orders_path)
        expect(flash[:alert])
          .to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
        expect(status_names(magic_order)).not_to include("Waiting to be Processed")
      end

      context "with a signed user session (the already-logged-in browser case)" do
        before { http_login!(owner) }

        it "approves: renders the confirmation page and appends Waiting to be Processed" do
          patch user_magic_approval_confirmation_job_orders_path,
                params: { token: token, approved: "true" }
          expect(response).to have_http_status(:ok)
          expect(response.body).to include("Thank You for Approving/Denying the Job Order!")
          expect(status_names(magic_order))
            .to eq(["Waiting for User Approval", "Waiting to be Processed"])
          expect(magic_order.job_order_statuses.last.user).to eq(owner)
          expect(ActionMailer::Base.deliveries.map(&:to)).to eq([["makerspace@uottawa.ca"], [owner.email]])
        end

        it "shows the status-updated notice on the confirmation page only, not on the next page" do
          patch user_magic_approval_confirmation_job_orders_path, params: { token: token, approved: "true" }
          notice = I18n.t("job_orders.alerts.updated_job_status_to_x", status: "Waiting to be Processed")
          expect(response.body).to include(ERB::Util.html_escape(notice))

          get job_orders_path
          expect(response.body).not_to include(ERB::Util.html_escape(notice))
        end

        it "denies: appends Declined, notifies staff and confirms to the customer" do
          patch user_magic_approval_confirmation_job_orders_path,
                params: { token: token, approved: "false" }
          expect(response).to have_http_status(:ok)
          expect(status_names(magic_order)).to end_with("Declined")
          expect(status_names(magic_order)).not_to include("Waiting to be Processed")
          expect(ActionMailer::Base.deliveries.map(&:to)).to eq([["makerspace@uottawa.ca"], [owner.email]])
          expect(ActionMailer::Base.deliveries.first.subject).to eq("A user has declined a Job Order")
        end

        it "keeps the decision and shows the confirmation page with the mail alert when a mail fails" do
          allow(Rails.error).to receive(:report)
          allow(JobOrderMailer).to receive(:send_job_user_declined).and_raise(Errno::ECONNREFUSED)
          patch user_magic_approval_confirmation_job_orders_path, params: { token: token, approved: "false" }

          expect(response).to have_http_status(:ok)
          expect(response.body).to include("Thank You for Approving/Denying the Job Order!")
          expect(response.body).to include(
            ERB::Util.html_escape(
              I18n.t("job_orders.alerts.decision_saved_email_failed", reference: response.request.request_id.first(8))
            )
          )
          expect(status_names(magic_order)).to end_with("Declined")
          expect(ActionMailer::Base.deliveries.map(&:to)).to eq([[owner.email]])
          expect(Rails.error).to have_received(:report).with(
            an_instance_of(Errno::ECONNREFUSED),
            hash_including(
              handled: true,
              context: hash_including(job_order_id: magic_order.id, operation: "staff decline email")
            )
          )
        end

        # The status check is the only "one-time" guard: the token itself stays
        # valid; replaying renders the guarded (non-updated) response.
        it "replays a spent token: error page, status untouched" do
          patch user_magic_approval_confirmation_job_orders_path,
                params: { token: token, approved: "true" }
          expect(response.body).to include("Thank You for Approving/Denying the Job Order!")
          count = JobOrderStatus.count
          patch user_magic_approval_confirmation_job_orders_path,
                params: { token: token, approved: "true" }
          expect(response).to have_http_status(:ok)
          expect(response.body).to include(I18n.t("errors.job_orders.approval_failed_title"))
          expect(response.body).to include(I18n.t("job_orders.alerts.status_change.wrong_state"))
          expect(JobOrderStatus.count).to eq(count)
          expect(status_names(magic_order)).to end_with("Waiting to be Processed")
        end
      end

      # the status row is attributed to the order's owner, so a
      # guest following the emailed link can approve or deny without signing in.
      it "mails staff and the customer once on an anonymous approval, and nothing on a replay" do
        2.times do
          patch user_magic_approval_confirmation_job_orders_path, params: { token: token, approved: "true" }
        end
        expect(ActionMailer::Base.deliveries.map(&:to)).to eq([["makerspace@uottawa.ca"], [owner.email]])
      end

      it "lets an anonymous visitor approve: the status is persisted and attributed to the order owner" do
        patch user_magic_approval_confirmation_job_orders_path,
              params: { token: token, approved: "true" }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Thank You for Approving/Denying the Job Order!")
        expect(status_names(magic_order)).to eq(["Waiting for User Approval", "Waiting to be Processed"])
        expect(magic_order.job_order_statuses.last.user).to eq(owner)
      end

      it "lets an anonymous visitor deny: Declined, attributed to the owner" do
        patch user_magic_approval_confirmation_job_orders_path,
              params: { token: token, approved: "false" }
        expect(status_names(magic_order)).to end_with("Declined")
        expect(magic_order.job_order_statuses.last.user).to eq(owner)
      end

      it "an anonymous replay of a spent link records nothing more" do
        2.times do
          patch user_magic_approval_confirmation_job_orders_path,
                params: { token: token, approved: "true" }
        end
        expect(response.body).to include(I18n.t("errors.job_orders.approval_failed_title"))
        expect(response.body).to include(I18n.t("job_orders.alerts.status_change.wrong_state"))
        expect(status_names(magic_order)).to eq(["Waiting for User Approval", "Waiting to be Processed"])
      end

      it "refuses a token that is not a signed approval token" do
        broken = "not-a-token"
        patch user_magic_approval_confirmation_job_orders_path,
              params: { token: broken, approved: "true" }
        expect(response).to redirect_to(job_orders_path)
      end
    end
  end

  # ------------------------------------------------------- pay (magic payment)

  describe "GET /job_orders/pay", mutant_expression: "JobOrdersController#pay" do
    # The Shopify GraphQL client is the boundary (no sockets): the first visit
    # creates the draft order, then fetches its invoice URL.
    let!(:shopify) do
      stub_shopify_admin!.tap { |fake| fake.invoice_url = "https://pay.example/inv" }
    end

    it "renders the payment-link page for a valid token on a COMPLETED order" do
      order = order_with_task!(owner: owner, status_key: :completed)
      # the quote action always writes service_price/quantity (0.0 when blank)
      order.job_tasks.first.build_job_task_quote(
        price: 29.99, service_price: 0, service_quantity: 0
      ).save!

      get pay_job_orders_path, params: { token: magic_pay_token_for(order) }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Proceed to the payment page")
      expect(response.body).to include("https://pay.example/inv")
      expect(response.body).to include("Total Quote:")
      # the draft order is created on a GET and only fetched later
      expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
      # the view reuses the controller's @payment_link, so a visit
      # is just create + the fetch inside create (no redundant second fetch).
      expect(shopify.calls.map { |c| c[:query][/\b(draftOrderCreate|getDraftOrder)\b/] })
        .to eq(%w[draftOrderCreate getDraftOrder])
      line_items = shopify.calls.first[:variables][:input][:lineItems]
      expect(line_items.map { |li| li[:title] })
        .to eq(["Task #1 Service Fee", "Line Items Total"])
      expect(line_items.first[:originalUnitPriceWithCurrency])
        .to eq(amount: BigDecimal("29.99"), currencyCode: "CAD")
    end

    # a valid token on a non-COMPLETED order used to 500 on a nil @job_order; it
    # now redirects to the order page (login for a guest) with the pay flash.
    it "redirects with the pay flash for a valid token on a non-COMPLETED order" do
      order = order_with_task!(owner: owner, status_key: :user_approval)
      get pay_job_orders_path, params: { token: magic_pay_token_for(order) }
      expect(response).to redirect_to(job_order_path(order.id))
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.pay_magic_link_expired"))
      expect(shopify.calls).to be_empty
    end

    it "redirects with the pay flash for a valid token of a soft-deleted order" do
      order = order_with_task!(owner: owner, status_key: :completed)
      minted = magic_pay_token_for(order)
      order.update!(is_deleted: true)
      get pay_job_orders_path, params: { token: minted }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.pay_magic_link_expired"))
    end

    # an unparsable, expired or legacy token gets the "invalid or
    # has expired" redirect instead of the nil @job_order crash. (A valid token
    # on a non-COMPLETED order is covered below.)
    it "redirects with the expired flash for an invalid token" do
      order_with_task!(owner: owner, status_key: :completed)
      get pay_job_orders_path, params: { token: "bogus-token" }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.pay_magic_link_expired"))
      expect(shopify.calls).to be_empty
    end

    it "redirects with the expired flash for a legacy token and for an approval token" do
      order = order_with_task!(owner: owner, status_key: :completed)
      [Rails.application.message_verifier(:job_order_id).generate(order.id), magic_link_token_for(order)].each do |bad|
        get pay_job_orders_path, params: { token: bad }
        expect(response).to redirect_to(job_orders_path)
        expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.pay_magic_link_expired"))
      end
      expect(shopify.calls).to be_empty
    end

    # pay links expire after 14 days. Order and token are created
    # BEFORE the clock moves.
    it "works for 14 days and is refused afterwards" do
      order = order_with_task!(owner: owner, status_key: :completed)
      minted = magic_pay_token_for(order)
      travel_to(13.days.from_now) do
        get pay_job_orders_path, params: { token: minted }
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("https://pay.example/inv")
      end
      travel_to(15.days.from_now) do
        get pay_job_orders_path, params: { token: minted }
        expect(response).to redirect_to(job_orders_path)
        expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.pay_magic_link_expired"))
      end
    end

    it "refuses a token issued for a different owner of the order" do
      order = order_with_task!(owner: owner, status_key: :completed)
      minted = magic_pay_token_for(order)
      order.update_columns(user_id: create(:user, :regular_user).id)
      get pay_job_orders_path, params: { token: minted }
      expect(response).to redirect_to(job_orders_path)
    end
  end
end

RSpec.describe "GET /job_orders/new design help card", type: :request, mutant_expression: "JobOrdersController*" do
  include JobOrdersSpecHelpers if defined?(JobOrdersSpecHelpers)

  let(:user) { create(:user, :regular_user) }

  before { log_in!(user) }

  it "offers the Design Services card with that type's id" do
    type = JobType.find_by(name: "Design Services") || JobType.create!(name: "Design Services", description: "d")
    get new_job_orders_path
    expect(response.body).to include(%(name="job_order[job_type_id]" id="job_order_job_type_id" value="#{type.id}"))
    expect(response.body).to include('name="redirect_step" id="redirect_step" value="2"')
  end

  it "still offers the card when create fails and the page is rendered again" do
    JobType.find_by(name: "Design Services") || JobType.create!(name: "Design Services", description: "d")
    seed_job_statuses! # create builds the Draft status row before it saves
    allow_any_instance_of(JobOrder).to receive(:save).and_return(false)
    expect { post job_orders_path, params: { job_order: { job_type_id: "" }, redirect_step: 1 } }
      .not_to change(JobOrder, :count)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include('name="redirect_step" id="redirect_step" value="2"')
  end

  it "shows the failure alert on the page that is rendered, and not on the next page" do
    seed_job_statuses!
    allow_any_instance_of(JobOrder).to receive(:save).and_return(false)
    post job_orders_path, params: { job_order: { job_type_id: "" }, redirect_step: 1 }
    expect(response.body).to include(I18n.t("errors.job_orders.create_failed"))

    get new_job_orders_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include(I18n.t("errors.job_orders.create_failed"))
  end

  it "hides the card when there is no Design Services type" do
    JobType.find_by(name: "Ready to Make") || JobType.create!(name: "Ready to Make", description: "r")
    JobType.where(name: "Design Services").destroy_all
    get new_job_orders_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include('name="redirect_step" id="redirect_step" value="2"')
    expect(response.body).to include('name="redirect_step" id="redirect_step" value="1"')
  end
end
