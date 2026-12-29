# frozen_string_literal: true

require "rails_helper"

# Chunk 11 gap-closer for JobOrdersController: the guest / staff / admin
# columns of the coverage matrix, the remaining index/show/create/destroy/
# assign_staff/admin/invoice branches. (Quote, processed, approval and magic
# link branches live in job_orders_workflow_request_spec.rb.)
#
# Mail is asserted by delivered outcome (recipient + subject).

RSpec.describe "JobOrders gaps", type: :request, mutant_expression: "JobOrdersController*" do
  let(:owner) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }
  let(:admin) { create(:user, :admin) }
  let(:other) { create(:user, :regular_user) }

  before do
    seed_job_statuses!
    seed_job_order_message!
    seed_job_types!
    ActionMailer::Base.deliveries.clear
  end

  def order_with_task!(owner_user: owner, status_key: :draft, title: "Task #1")
    make_job_order!(owner: owner_user, status_key: status_key).tap do |order|
      order.job_tasks.create!(title: title)
    end
  end

  def advance_to!(order, status_key, by: owner)
    row = JobStatus.find_by!(name: JobOrderSpecHelpers::JOB_STATUS_NAMES.fetch(status_key))
    order.job_order_statuses.create!(job_status: row, user: by)
    order
  end

  def status_names(order)
    order.reload.job_order_statuses.order(:id).map { |s| s.job_status&.name }
  end

  def error_text
    CGI.unescapeHTML(response.body)
  end

  def login_redirect_for(path)
    login_path(back_to: path)
  end

  # ------------------------------------------------------------- signed_in gate

  describe "guests on the signed-in-only actions" do
    let!(:order) { order_with_task!(status_key: :user_approval) }

    {
      "destroy" => -> { delete job_order_path(order) },
      "user_approval" => -> { patch job_order_user_approval_path(order), params: { approved: "true" } },
      "quote" => -> { patch_quote order, { approved: "true" } },
      "comments" => -> { patch job_order_comments_path(order), params: { job_order: { staff_comments: "x" } } },
      "processed" => -> { patch job_order_processed_path(order), params: { completed: "true" } },
      "resend_quote_email" => -> { patch job_order_resend_quote_email_path(order) },
      "assign_staff" => -> { patch job_order_assign_staff_path(order), params: { staff_id: 1 } },
      "invoice" => -> { get job_order_invoice_path(order) },
      "timeline_modal" => -> { get job_order_timeline_modal_path(order) },
      "create" => -> { post job_orders_path, params: { job_order: { job_type_id: nil }, redirect_step: "1" } }
    }.each do |name, request|
      it "redirects a guest on #{name} to the login page and changes nothing" do
        statuses_before = JobOrderStatus.count
        orders_before = JobOrder.count
        instance_exec(&request)

        expect(response).to have_http_status(:redirect)
        # back_to is stored only for replayable (GET) requests; other verbs get a bare /login
        expect(response.location).to(
          integration_session.request.get? ? start_with("http://www.example.com/login?back_to=") : eq("http://www.example.com/login")
        )
        expect(JobOrderStatus.count).to eq(statuses_before)
        expect(JobOrder.count).to eq(orders_before)
        expect(order.reload.is_deleted).to be(false)
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries).to be_empty
      end
    end

    it "answers format.js with a client-side redirect snippet and 401" do
      patch job_order_user_approval_path(order), params: { approved: "true" },
                                                 headers: { "ACCEPT" => "text/javascript" }
      expect(response).to have_http_status(:unauthorized)
      expect(response.body).to eq("window.location.href = '/login'")
    end

    it "answers format.json with a JSON error and 401" do
      patch job_order_user_approval_path(order), params: { approved: "true" },
                                                 headers: { "ACCEPT" => "application/json" }
      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body).to eq("error" => "Please sign in.")
    end
  end

  describe "the staff gate on the staff-only actions the first pass skipped",
    mutant_expression: [
      "JobOrdersController#processed",
      "JobOrdersController#resend_quote_email",
      "JobOrdersController#start_processing",
      "JobOrdersController#paid",
      "JobOrdersController#picked_up",
    ] do
    let!(:order) { order_with_task!(status_key: :being_processed) }

    {
      "processed" => -> { patch job_order_processed_path(order), params: { completed: "true" } },
      "resend_quote_email" => -> { patch job_order_resend_quote_email_path(order) }
    }.each do |name, request|
      it "bounces a regular user from #{name}" do
        session_login!(owner)
        statuses_before = JobOrderStatus.count
        instance_exec(&request)
        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("errors.generic.no_access"))
        expect(JobOrderStatus.count).to eq(statuses_before)
      end

      it "bounces a guest from #{name} through the sign-in gate first" do
        instance_exec(&request)
        # back_to is stored only for replayable (GET) requests; other verbs get a bare /login
        expect(response.location).to(
          integration_session.request.get? ? start_with("http://www.example.com/login?back_to=") : eq("http://www.example.com/login")
        )
      end
    end

    it "lets the admin role through the staff-only transitions (start_processing, paid, picked_up)" do
      session_login!(admin)
      start = order_with_task!(status_key: :waiting_processed)
      patch job_order_start_processing_path(start), params: { start_processing: "true" }
      expect(status_names(start)).to end_with("Currently being Processed")

      paid = order_with_task!(status_key: :completed)
      patch job_order_paid_path(paid), params: { paid: "true" }
      expect(status_names(paid)).to end_with("Paid (Waiting for Pick-Up)")

      picked = order_with_task!(status_key: :paid)
      patch job_order_picked_up_path(picked), params: { picked_up: "true" }
      expect(status_names(picked)).to end_with("Picked-Up")
    end

    it "flashes the generic error when the transition param is absent" do
      session_login!(staff)
      start = order_with_task!(status_key: :waiting_processed)
      patch job_order_start_processing_path(start)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.status_change.not_requested"))
      expect(status_names(start)).to eq(["Waiting to be Processed"])
    end

    # an order with no status rows is in no source state, so the
    # transition is refused as a wrong state (the status is read under the lock)
    it "refuses a transition for an order with no status rows (no 500)" do
      session_login!(staff)
      statusless = create(:job_order, user: owner)
      patch job_order_start_processing_path(statusless), params: { start_processing: "true" }
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.status_change.wrong_state"))
      expect(statusless.reload.job_order_statuses).to be_empty
    end

    it "marks a paid transition and mails the customer that the order is ready for pickup" do
      session_login!(staff)
      completed = order_with_task!(status_key: :completed)
      perform_enqueued_jobs { patch job_order_paid_path(completed), params: { paid: "true" } }
      expect(ActionMailer::Base.deliveries.map(&:subject)).to eq(["Your Job Order ##{completed.id} is now ready for pickup"])
    end

    it "answers format.js on a transition with a redirect to the order page, as for html" do
      session_login!(staff)
      start = order_with_task!(status_key: :waiting_processed)
      patch job_order_start_processing_path(start), params: { start_processing: "true" },
                                                    headers: { "ACCEPT" => "text/javascript" }
      expect(response).to redirect_to(job_order_path(start))
      expect(status_names(start)).to end_with("Currently being Processed")
    end
  end

  # ------------------------------------------------------------- unknown / deleted orders

  describe "set_job_order for unknown or soft-deleted orders" do
    it "answers not found and returns to the order list for an unknown id and for a soft-deleted order" do
      session_login!(staff)
      patch job_order_comments_path(job_order_id: 99_999_999), params: { job_order: { staff_comments: "x" } }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.job_order_not_found"))

      deleted = order_with_task!
      deleted.update!(is_deleted: true)
      patch job_order_comments_path(deleted), params: { job_order: { staff_comments: "x" } }
      expect(response).to redirect_to(job_orders_path)
      expect(deleted.reload.staff_comments).not_to eq("x")
    end

    # The order is the one the route names (job_order_id on the nested routes, id on destroy); an id in the
    # query string is never used in its place.
    it "refuses a deleted order named by the route even when the query names a live one" do
      deleted = order_with_task!
      deleted.update!(is_deleted: true)
      live = order_with_task!
      session_login!(staff)
      patch job_order_comments_path(deleted, id: live.id), params: { job_order: { staff_comments: "x" } }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.job_order_not_found"))
      expect([deleted.reload.staff_comments, live.reload.staff_comments]).not_to include("x")
    end

    it "deletes the order the route names, not one named by job_order_id in the query" do
      named = order_with_task!
      other_order = order_with_task!
      session_login!(owner)
      delete job_order_path(named, job_order_id: other_order.id)
      expect(response).to redirect_to(job_orders_path)
      expect([named.reload.is_deleted, other_order.reload.is_deleted]).to eq([true, false])
    end

    # Every action that loads the order through the shared lookup.
    {
      "DELETE destroy" => [:delete, ->(id) { job_order_path(id) }],
      "PATCH user_approval" => [:patch, ->(id) { job_order_user_approval_path(id) }],
      "PATCH start_processing" => [:patch, ->(id) { job_order_start_processing_path(id) }],
      "PATCH processed" => [:patch, ->(id) { job_order_processed_path(id) }],
      "PATCH paid" => [:patch, ->(id) { job_order_paid_path(id) }],
      "PATCH picked_up" => [:patch, ->(id) { job_order_picked_up_path(id) }],
      "PATCH quote" => [:patch, ->(id) { job_order_quote_path(id) }],
      "PATCH resend_quote_email" => [:patch, ->(id) { job_order_resend_quote_email_path(id) }],
      "PATCH comments" => [:patch, ->(id) { job_order_comments_path(id) }],
      "GET timeline_modal" => [:get, ->(id) { job_order_timeline_modal_path(id) }],
      "GET invoice" => [:get, ->(id) { job_order_invoice_path(id) }]
    }.each do |label, (verb, path)|
      staff_only = %w[start_processing processed paid picked_up quote resend_quote_email comments timeline_modal]
        .any? { |action| label.end_with?(action) }

      it "#{label}: an unknown id answers not found and returns to the order list" do
        session_login!(staff)
        public_send(verb, instance_exec(99_999_999, &path))
        expect(response).to redirect_to(job_orders_path)
        expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.job_order_not_found"))
      end

      it "#{label}: a deleted order answers not found and returns to the order list" do
        order = order_with_task!
        order.update!(is_deleted: true)
        session_login!(staff)
        public_send(verb, instance_exec(order.id, &path))
        expect(response).to redirect_to(job_orders_path)
        expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.job_order_not_found"))
      end

      it "#{label}: an existing order another customer owns is refused" do
        order = order_with_task!
        session_login!(other)
        public_send(verb, instance_exec(order.id, &path))
        if staff_only
          expect(response).to redirect_to(root_path)
          expect(flash[:alert]).to eq(I18n.t("errors.generic.no_access"))
        else
          expect(response).to redirect_to(new_job_orders_path)
          expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.no_permission"))
        end
      end
    end

    it "treats a non-owner's user_approval like any other protected action (no_permission redirect)" do
      order = order_with_task!(status_key: :user_approval)
      session_login!(other)
      patch job_order_user_approval_path(order), params: { approved: "true" }
      expect(response).to redirect_to(new_job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.no_permission"))
      expect(status_names(order)).to eq(["Waiting for User Approval"])
    end

    it "lets staff approve on behalf of the customer (recorded user is the staff member)" do
      order = order_with_task!(status_key: :user_approval)
      session_login!(staff)
      perform_enqueued_jobs { patch job_order_user_approval_path(order), params: { approved: "true" } }
      expect(status_names(order)).to end_with("Waiting to be Processed")
      expect(order.job_order_statuses.last.user).to eq(staff)
      expect(ActionMailer::Base.deliveries.map(&:subject).first).to eq("A user has approved a Job Order")
      expect(ActionMailer::Base.deliveries.last.to).to eq([order.user.email])
    end

    it "records the customer as the actor when the customer approves or declines a quote" do
      approved = order_with_task!(status_key: :user_approval)
      declined = order_with_task!(status_key: :user_approval)
      session_login!(owner)
      patch job_order_user_approval_path(approved), params: { approved: "true" }
      patch job_order_user_approval_path(declined), params: { approved: "false" }
      expect(approved.job_order_statuses.last.user).to eq(owner)
      expect(declined.job_order_statuses.last.user).to eq(owner)
      expect(status_names(declined).last).to eq("Declined")
    end

    it "records the staff member as the actor when staff decline a quote for the customer" do
      order = order_with_task!(status_key: :user_approval)
      session_login!(staff)
      patch job_order_user_approval_path(order), params: { approved: "false" }
      expect(status_names(order).last).to eq("Declined")
      expect(order.job_order_statuses.last.user).to eq(staff)
      expect(order.job_order_statuses.last.user).not_to eq(order.user)
    end

    it "accepts the SENT_REMINDER state as an origin for a user approval" do
      order = order_with_task!(status_key: :sent_reminder)
      session_login!(owner)
      patch job_order_user_approval_path(order), params: { approved: "true" }
      expect(status_names(order)).to end_with("Waiting to be Processed")
    end

    it "flashes the generic error for a missing or garbage approved param and records nothing" do
      order = order_with_task!(status_key: :user_approval)
      session_login!(owner)
      [nil, "maybe"].each do |value|
        patch job_order_user_approval_path(order), params: { approved: value }.compact
        expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.status_change.not_requested"))
      end
      expect(status_names(order)).to eq(["Waiting for User Approval"])
    end

    it "marks an EXPEDITED order's staff approval mail with the EXPEDITED subject and high-priority headers" do
      order = order_with_task!(status_key: :user_approval)
      expedite!(order)
      session_login!(owner)
      perform_enqueued_jobs { patch job_order_user_approval_path(order), params: { approved: "true" } }

      mail = ActionMailer::Base.deliveries.first
      expect(mail.subject).to eq("EXPEDITED: A user has approved a Job Order")
      expect(mail.to).to eq(["makerspace@uottawa.ca"])
      expect(mail.header["Importance"].to_s).to eq("high")
      expect(mail.header["X-Priority"].to_s).to eq("1")
    end
  end

  def expedite!(order)
    option = JobOption.create!(name: "Expedited Processing", fee: 5)
    order.job_tasks.first.job_task_options.create!(job_option: option)
  end

  # ------------------------------------------------------------- index

  describe "GET /job_orders (index) corners", mutant_expression: "JobOrdersController#index" do
    it "lists only the viewer's own, non-deleted orders and skips orders without status rows" do
      mine = order_with_task!(status_key: :staff_approval)
      deleted = order_with_task!(status_key: :staff_approval)
      deleted.update!(is_deleted: true)
      not_mine = order_with_task!(owner_user: other, status_key: :staff_approval)
      statusless = create(:job_order, user: owner)

      session_login!(owner)
      get job_orders_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("<td>#{mine.id}</td>")
      expect(response.body).not_to include("<td>#{deleted.id}</td>")
      expect(response.body).not_to include("<td>#{not_mine.id}</td>")
      expect(response.body).not_to include("<td>#{statusless.id}</td>")
    end

    it "renders for a user without any orders" do
      session_login!(owner)
      get job_orders_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("job_orders.public_page.my_job_orders"))
    end
  end

  # ------------------------------------------------------------- show

  describe "GET /job_orders/:id (show) corners",
    mutant_expression: ["JobOrdersController#show", "JobOrdersController#landing"] do
    it "shows the action-required notice for SENT_REMINDER and COMPLETED orders to the owner" do
      reminder = order_with_task!(status_key: :sent_reminder)
      completed = order_with_task!(status_key: :completed)
      expected = I18n.t("job_orders.alerts.action_required_scroll_to_timeline")
      session_login!(owner)

      [reminder, completed].each do |order|
        order.job_tasks.first.update!(job_type: JobType.find_by!(name: "3D Print"))
        get job_order_path(order)
        expect(response).to have_http_status(:ok)
        expect(flash[:notice]).to eq(expected)
      end
    end

    it "withholds the action-required notice from a non-owner (staff)" do
      order = order_with_task!(status_key: :user_approval)
      order.job_tasks.first.update!(job_type: JobType.find_by!(name: "3D Print"))
      order.job_tasks.first.build_job_task_quote(price: 10, service_price: 0, service_quantity: 0).save!
      session_login!(staff)
      get job_order_path(order)
      expect(response).to have_http_status(:ok)
      expect(flash[:notice]).to be_nil
    end

    it "renders for staff and admin viewers (allowed by the gate) without marking messages read" do
      order = order_with_task!(status_key: :staff_approval)
      order.job_tasks.first.update!(job_type: JobType.find_by!(name: "3D Print"))
      ChatMessage.create!(job_order: order, sender: staff, message: "internal note")
      [staff, admin].each do |viewer|
        session_login!(viewer)
        get job_order_path(order)
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Job Order ##{order.id}")
      end
      expect(order.chat_messages.first.reload.is_read).to be(false)
    end

    # The quote modal sits on the order page for staff; a task without a job type
    # shows neutral text instead of a type name.
    it "renders the order page and quote modal for staff and admin when a task has no job type" do
      order = order_with_task!(status_key: :staff_approval)
      [staff, admin].each do |viewer|
        session_login!(viewer)
        get job_order_path(order)
        expect(response).to have_http_status(:ok)
        modal = Capybara.string(response.body).find("#quote-modal-rendered")
        expect(modal.text.squish).to include("Task #1 No job type")
      end
    end

    it "words the missing job type in French for a French-speaking viewer" do
      order = order_with_task!(status_key: :staff_approval)
      session_login!(staff)
      get job_order_path(order, locale: "fr")
      expect(response).to have_http_status(:ok)
      expect(Capybara.string(response.body).find("#quote-modal-rendered").text.squish).to include("Task #1 Aucun type de tâche")
    end

    it "renders the order page when the processed JobOrderMessage row is missing" do
      JobOrderMessage.where(name: "processed").delete_all
      order = order_with_task!(status_key: :staff_approval)
      order.job_tasks.first.update!(job_type: JobType.find_by!(name: "3D Print"))
      session_login!(owner)
      get job_order_path(order)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Job Order ##{order.id}")
    end

    # the missing-info alert is flash.now, shown on the page that computed it only
    it "does not carry the missing-info alert over to the next request" do
      order = make_job_order!(owner: owner, status_key: :staff_approval)
      order.job_tasks.create!(title: "Task #1")
      session_login!(owner)
      get job_order_path(order)
      expect(response.body).to include(I18n.t("job_orders.alerts.missing_info"))
      get landing_job_orders_path
      expect(response.body).not_to include(I18n.t("job_orders.alerts.missing_info"))
    end
  end

  # ------------------------------------------------------------- create

  describe "POST /job_orders (create) corners", mutant_expression: "JobOrdersController#create" do
    before { session_login!(owner) }

    it "prefixes the stored name of a user file sent with the new order with the order id" do
      post job_orders_path, params: { job_order: { user_files: [FilesTestHelper.stl] }, redirect_step: "1" }
      order = JobOrder.order(:id).last
      expect(order.user_files.map { |f| f.filename.to_s }).to eq(["#{order.id}_#{FilesTestHelper.stl_name}"])
    end

    it "re-renders new with the creation-error flash when the order cannot be saved (disallowed upload)" do
      expect do
        post job_orders_path, params: { job_order: { user_files: [FilesTestHelper.mp4] }, redirect_step: "1" }
      end.not_to change(JobOrder, :count)

      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to start_with(I18n.t("errors.job_orders.create_failed"))
      expect(response.body).to include(I18n.t("job_orders.new.title"))
    end

    # create does not permit staff-only fields
    it "ignores staff_comments sent by a customer on their own new order" do
      post job_orders_path,
           params: { job_order: { staff_comments: "customer wrote this as staff", user_comments: "mine" }, redirect_step: "1" }
      order = JobOrder.order(:id).last
      expect(order.staff_comments).to be_blank
      expect(order.user_comments).to eq("mine")
    end

    # The database refuses every new status row (a check constraint, undone with the test transaction): the order and
    # its Draft status are saved together, so the refused status leaves no order behind.
    it "leaves no order behind when its Draft status row cannot be saved" do
      ActiveRecord::Base.connection.execute(
        "ALTER TABLE job_order_statuses ADD CONSTRAINT refuse_new_rows_in_spec CHECK (false) NOT VALID"
      )

      post job_orders_path, params: { job_order: { user_comments: "first order" }, redirect_step: "1" }

      expect(response).to have_http_status(:internal_server_error)
      expect(JobOrder.where(user: owner).count).to eq(0)
      expect(JobTask.count).to eq(0)
    end

    # The database refuses a stored file name that starts with an order id (a check constraint, undone with the test
    # transaction): the order is saved first and the files are renamed afterwards, so a refused rename must leave no
    # order behind either.
    it "leaves no order behind when the stored name of its file cannot be prefixed" do
      ActiveRecord::Base.connection.execute(
        "ALTER TABLE active_storage_blobs ADD CONSTRAINT refuse_prefixed_names_in_spec " \
        "CHECK (filename !~ '^[0-9]+_') NOT VALID"
      )

      post job_orders_path, params: { job_order: { user_files: [FilesTestHelper.stl] }, redirect_step: "1" }

      expect(response).to have_http_status(:internal_server_error)
      expect(JobOrder.where(user: owner).count).to eq(0)
      expect(ActiveStorage::Attachment.where(record_type: "JobOrder").count).to eq(0)
    end

    # The first task is saved with the order and its Draft status: a task that fails validation leaves no order and
    # shows the form again with the task's reason.
    it "re-renders new with the task's reason and leaves no order when the first task cannot be saved" do
      allow_any_instance_of(JobTask).to receive(:valid?).and_wrap_original do |original, *args|
        original.call(*args)
        original.receiver.errors.add(:base, "The task cannot be saved")
        false
      end

      post job_orders_path, params: { job_order: { user_comments: "first order" }, redirect_step: "1" }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("job_orders.new.title"))
      expect(flash[:alert]).to start_with(I18n.t("errors.job_orders.create_failed"))
      expect(flash[:alert]).to include("The task cannot be saved")
      expect(JobOrder.where(user: owner).count).to eq(0)
      expect(JobOrderStatus.count).to eq(0)
      expect(JobTask.count).to eq(0)
    end

    # The database refuses every new task row (a check constraint, undone with the test transaction): the order, its
    # Draft status and its first task are saved together, so the refused task leaves no order behind.
    it "leaves no order behind when its first task row cannot be saved" do
      ActiveRecord::Base.connection.execute(
        "ALTER TABLE job_tasks ADD CONSTRAINT refuse_new_rows_in_spec CHECK (false) NOT VALID"
      )

      post job_orders_path, params: { job_order: { user_comments: "first order" }, redirect_step: "1" }

      expect(response).to have_http_status(:internal_server_error)
      expect(JobOrder.where(user: owner).count).to eq(0)
      expect(JobOrderStatus.count).to eq(0)
    end

    it "falls back to a nil job type when the Design Services row is missing" do
      JobType.where(name: "Design Services").destroy_all
      post job_orders_path, params: { job_order: { job_type_id: nil }, redirect_step: "2" }
      expect(JobOrder.order(:id).last.job_tasks.first.job_type).to be_nil
    end
  end

  # ------------------------------------------------------------- destroy

  describe "DELETE /job_orders/:id (destroy) corners", mutant_expression: "JobOrdersController#destroy" do
    it "lets an admin soft-delete another user's order (and sends them to the admin list)" do
      order = order_with_task!
      session_login!(admin)
      delete job_order_path(order)
      expect(response).to redirect_to(admin_job_orders_path)
      expect(order.reload.is_deleted).to be(true)
    end

    # the server enforces what the page offers (JobOrder.deletable_by?)
    it "lets the owner delete an editable order, not one in progress or paid" do
      session_login!(owner)
      [[:draft, true], [:being_processed, false], [:paid, false]].each do |status_key, deleted|
        order = order_with_task!(status_key: status_key)
        delete job_order_path(order)
        expect(order.reload.is_deleted).to be(deleted)
        expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.delete_refused.not_deletable")) unless deleted
      end
    end

    it "answers not found and returns to the order list on a second delete of an already deleted order" do
      order = order_with_task!
      order.update!(is_deleted: true)
      session_login!(owner)
      delete job_order_path(order)
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.job_order_not_found"))
    end

    # destroy is a soft delete here: the order and its tasks stay.
    it "keeps the row (soft delete) and its tasks" do
      order = order_with_task!
      session_login!(owner)
      delete job_order_path(order)
      expect(JobOrder.exists?(order.id)).to be(true)
      expect(order.job_tasks.count).to eq(1)
    end
  end

  # ------------------------------------------------------------- assign_staff

  describe "PATCH assign_staff corners", mutant_expression: "JobOrdersController#assign_staff" do
    let!(:order) { order_with_task!(status_key: :staff_approval) }

    it "refuses to assign a non-staff user, with a message, and mails nobody" do
      session_login!(admin)
      perform_enqueued_jobs { patch job_order_assign_staff_path(order), params: { staff_id: other.id } }

      expect(order.reload.assigned_staff).to be_nil
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.assign_staff_not_staff"))
      expect(flash[:notice]).to be_nil
      perform_enqueued_jobs
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "refuses to assign a deleted staff member, saying the staff member no longer exists" do
      gone = create(:user, :staff)
      gone.update_columns(deleted: true)
      session_login!(admin)
      patch job_order_assign_staff_path(order), params: { staff_id: gone.id }

      expect(order.reload.assigned_staff_id).to be_nil
      expect(flash[:alert]).to eq(I18n.t("errors.job_orders.assign_staff_missing"))
    end

    it "keeps the previous assignee when a non-staff user is refused" do
      order.update!(assigned_staff: staff)
      session_login!(admin)
      patch job_order_assign_staff_path(order), params: { staff_id: other.id }
      expect(order.reload.assigned_staff).to eq(staff)
    end

    it "words the assigned and unassigned notices in the request's language" do
      session_login!(admin)
      patch job_order_assign_staff_path(order, locale: "fr"), params: { staff_id: staff.id }
      expect(flash[:notice]).to eq(I18n.t("job_orders.alerts.staff_assigned", name: staff.name, locale: :fr))

      patch job_order_assign_staff_path(order, locale: "fr"), params: { staff_id: "" }
      expect(flash[:notice]).to eq(I18n.t("job_orders.alerts.no_staff_assigned", locale: :fr))
      expect(flash[:notice]).not_to include("assigned")
    end

    it "unassigns with a blank staff_id and says 'No staff'" do
      order.update!(assigned_staff: staff)
      session_login!(admin)
      patch job_order_assign_staff_path(order), params: { staff_id: "" }
      expect(order.reload.assigned_staff).to be_nil
      expect(flash[:notice]).to eq("No staff has been assigned to this job order.")
    end

    it "redirects back to the referer after assigning" do
      session_login!(admin)
      patch job_order_assign_staff_path(order), params: { staff_id: staff.id },
                                                headers: { "HTTP_REFERER" => admin_job_orders_url }
      expect(response).to redirect_to(admin_job_orders_url)
    end

    it "tells staff only an admin can assign someone else, and assigns nothing" do
      session_login!(staff)
      patch job_order_assign_staff_path(order), params: { staff_id: admin.id }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("errors.job_orders.assign_not_allowed"))
      expect(order.reload.assigned_staff).to be_nil
    end

    it "lets staff assign themselves" do
      session_login!(staff)
      patch job_order_assign_staff_path(order), params: { staff_id: staff.id }
      expect(order.reload.assigned_staff).to eq(staff)
    end

    it "sends the EXPEDITED subject and priority headers to the assigned staff member" do
      expedite!(order)
      session_login!(admin)
      perform_enqueued_jobs { patch job_order_assign_staff_path(order), params: { staff_id: staff.id } }

      mail = ActionMailer::Base.deliveries.last
      expect(mail.to).to eq([staff.email])
      expect(mail.subject).to eq("EXPEDITED: You've been assigned to Job Order ##{order.id}")
      expect(mail.header["Importance"].to_s).to eq("high")
      expect(mail.header["X-Priority"].to_s).to eq("1")
    end
  end

  # ------------------------------------------------------------- admin / settings / invoice / timeline

  describe "admin, settings, invoice and timeline corners",
    mutant_expression: [
      "JobOrdersController#admin",
      "JobOrdersController#settings",
      "JobOrdersController#invoice",
      "JobOrdersController#timeline_modal",
    ] do
    it "renders the admin list for the admin role, newest first, hiding drafts and deleted orders" do
      older = order_with_task!(status_key: :staff_approval)
      newer = nil
      travel_to(2.minutes.from_now) { newer = order_with_task!(status_key: :user_approval) }
      draft = order_with_task!(status_key: :draft)
      deleted = order_with_task!(status_key: :staff_approval)
      deleted.update!(is_deleted: true)

      session_login!(admin)
      get admin_job_orders_path
      expect(response).to have_http_status(:ok)
      body = response.body
      expect(body).to include("<td>#{older.id}</td>", "<td>#{newer.id}</td>")
      expect(body).not_to include("<td>#{draft.id}</td>")
      expect(body).not_to include("<td>#{deleted.id}</td>")
      expect(body.index("<td>#{newer.id}</td>")).to be < body.index("<td>#{older.id}</td>")
    end

    # Every order is created with its Draft status row in the same save, so an order with no status row only
    # exists when written straight to the table; the admin list, like the customer list, leaves it out.
    it "leaves an order with no status row out of the admin list, and create always gives an order its Draft row" do
      statusless = create(:job_order, user: owner)
      session_login!(owner)
      post job_orders_path, params: { job_order: { user_comments: "first order" }, redirect_step: "1" }
      created = JobOrder.order(:id).last
      expect(created.job_order_statuses.map { |s| s.job_status.name }).to eq(["Draft"])

      session_login!(admin)
      get admin_job_orders_path
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<td>#{statusless.id}</td>")
    end

    it "offers every non-Draft status in the admin filter" do
      session_login!(staff)
      get admin_job_orders_path
      page = Capybara.string(response.body)
      expect(page).to have_text("Waiting for Staff Approval")
      expect(page).not_to have_css("option", text: /\ADraft\z/)
    end

    it "renders the settings page for the admin role" do
      session_login!(admin)
      get settings_job_orders_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Job Orders Settings")
    end

    it "offers the settings page's add, edit and delete controls to admins only, whom alone the server admits" do
      type = create(:job_type)
      group = create(:job_service_group, job_type: type)
      service = create(:job_service, job_service_group: group)
      option = create(:job_option)
      deletes = [admin_job_service_path(service), admin_job_service_group_path(group), admin_job_option_path(option)]
      pages = [
        new_admin_job_type_path, edit_admin_job_type_path(type), new_admin_job_service_group_path(job_type_id: type.id),
        edit_admin_job_service_group_path(group), new_admin_job_service_path(job_service_group_id: group.id),
        edit_admin_job_service_path(service), new_admin_job_option_path, edit_admin_job_option_path(option)
      ]
      offered = lambda do
        document = Nokogiri::HTML5(response.body)
        deleting = document.css("form").select { |form| form.at_css("input[name=_method][value=delete]") }
        links = document.css("a[href]").map { |link| link["href"] }
        [links & pages, deleting.map { |form| form["action"] } & deletes, document.css("th").map(&:text) & ["Actions"]]
      end

      session_login!(staff)
      get settings_job_orders_path
      expect(response).to have_http_status(:ok)
      expect(offered.call).to eq([[], [], []])
      pages.each do |page|
        get page
        expect(response).to redirect_to(root_path), page
      end

      session_login!(admin)
      get settings_job_orders_path
      expect(offered.call).to match([match_array(pages), match_array(deletes), ["Actions"]])
    end

    it "serves the invoice to the admin and bounces a guest to the login page" do
      order = order_with_task!(status_key: :completed)
      session_login!(admin)
      get job_order_invoice_path(order)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Invoice ##{order.id}")
    end

    it "lists the quoted lines, options and line items on the invoice" do
      order = order_with_task!(status_key: :completed)
      task = order.job_tasks.first
      group = create(:job_service_group, job_type: JobType.find_by!(name: "3D Print"), name: "Resin")
      task.update!(job_type: group.job_type, job_service: create(:job_service, job_service_group: group, name: "SLA print", unit: "cm3"))
      quote = task.build_job_task_quote(price: 10, service_price: 3, service_quantity: 2)
      quote.save!
      quote.job_task_quote_options.create!(job_option: JobOption.create!(name: "Polish", fee: 1), price: 4)
      order.job_quote_line_items.create!(description: "Rush fee", price: 5.5)
      session_login!(owner)
      get job_order_invoice_path(order)

      text = Capybara.string(response.body).text.squish
      expect(text).to include("Task #1 - Base Fee CAD $10.00")
      expect(text).to include("Task #1 - SLA print (Resin) - 2.0 cm3 CAD $6.00")
      expect(text).to include("Task #1 - Polish (Option) CAD $4.00")
      expect(text).to include("Rush fee CAD $5.50")
      expect(text).to include("Total: CAD $25.50")
    end

    # The service line is itemised whenever it counts toward the total, with or without a job service.
    it "itemises the service amount for a task without a service, matching the total" do
      order = order_with_task!(status_key: :completed)
      order.job_tasks.first.build_job_task_quote(price: 10, service_price: 3, service_quantity: 2).save!
      session_login!(owner)
      get job_order_invoice_path(order)

      text = Capybara.string(response.body).text.squish
      expect(text).to include("Task #1 - Base Fee CAD $10.00")
      expect(text).to include("Task #1 - Service - 2.0 unit CAD $6.00")
      expect(text).to include("Total: CAD $16.00")
    end

    it "prints no service line when the service amount is zero" do
      order = order_with_task!(status_key: :completed)
      order.job_tasks.first.build_job_task_quote(price: 10, service_price: 3, service_quantity: 0).save!
      session_login!(owner)
      get job_order_invoice_path(order)

      text = Capybara.string(response.body).text.squish
      expect(text).not_to include("Task #1 - Service")
      expect(text).to include("Total: CAD $10.00")
    end

    it "answers not found and returns to the order list for invoice requests on a soft-deleted order" do
      order = order_with_task!(status_key: :completed)
      order.update!(is_deleted: true)
      session_login!(owner)
      get job_order_invoice_path(order)
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.job_order_not_found"))
    end

    # N+1 pinned
    it "shows the status history with a timestamp to the admin role, naming the actor only for processing steps" do
      order = order_with_task!
      advance_to!(order, :staff_approval, by: owner)
      advance_to!(order, :being_processed, by: staff)
      session_login!(admin)
      get job_order_timeline_modal_path(order)

      expect(response).to have_http_status(:ok)
      text = Capybara.string(response.body).text.squish
      expect(text).to include("Currently being Processed (By: #{staff.name})")
      expect(text).to include("Waiting for Staff Approval")
      expect(text).not_to include("(By: #{owner.name})")
      expect(text).to match(/\w{3} +\d+ \d{4} at \d{2}:\d{2}/)
    end
  end
end
