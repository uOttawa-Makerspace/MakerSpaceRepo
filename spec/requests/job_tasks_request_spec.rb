# frozen_string_literal: true

require "rails_helper"

# Characterization spec for JobTasksController (chunk 6 "JobOrders").
#
# Pins the CURRENT observable behavior of the wizard/step machinery so a later
# refactor can prove no change. Notable current behaviors pinned here:
# * Gates: create, update and destroy need sign-in and the order owner or an admin;
#   `edit` needs sign-in and owner, staff or admin.
# * The route is verb-bespoke: POST /job_orders/:job_order_id/task (create),
#   GET/PATCH/PUT/DELETE /job_orders/:job_order_id/task/:id.
# * Rails 8.1 test env maps app errors to a 500 (debug page) and
#   ActiveRecord::RecordNotFound to a 404 — both are pinned as-is.
RSpec.describe "JobTasks (HTTP contract)", type: :request, mutant_expression: "JobTasksController*" do
  let(:owner) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }
  let(:admin) { create(:user, :admin) }
  let(:other) { create(:user, :regular_user) }

  before do
    seed_job_statuses!
    seed_job_types!
    ActionMailer::Base.deliveries.clear
  end

  def order_with_task!(status_key: :draft, owner_user: owner, title: "Task #1")
    make_job_order!(owner: owner_user, status_key: status_key).tap do |order|
      order.job_tasks.create!(title: title)
    end
  end

  def wizard_path_for(order, task, step)
    edit_job_order_job_task_path(order, task, step: step)
  end

  def status_names(order)
    order.reload.job_order_statuses.order(:id).map { |s| s.job_status&.name }
  end

  # ------------------------------------------------------------- POST create

  describe "POST /job_orders/:job_order_id/task (create)", mutant_expression: "JobTasksController#create" do
    it "appends the next numbered task for the signed-in owner and redirects to wizard step 1" do
      order = order_with_task!
      session_login!(owner)

      expect do
        post job_order_job_tasks_path(order)
      end.to change { order.reload.job_tasks.count }.by(1)

      task = order.job_tasks.last
      expect(task.title).to eq("Task #2")
      expect(task.job_type).to be_nil
      expect(response).to redirect_to(wizard_path_for(order, task, 1))
    end

    it "numbers after the highest 'Task #N' even when there are gaps, and leaves existing titles alone" do
      order = order_with_task!
      order.job_tasks.create!(title: "Task #5")
      session_login!(owner)

      post job_order_job_tasks_path(order)
      expect(order.reload.job_tasks.order(:id).pluck(:title)).to eq(["Task #1", "Task #5", "Task #6"])
    end

    it "ignores titles that are not 'Task #N' when numbering" do
      order = make_job_order!(owner: owner)
      order.job_tasks.destroy_all
      order.job_tasks.create!(title: "Bracket")
      session_login!(owner)

      post job_order_job_tasks_path(order)
      expect(order.reload.job_tasks.order(:id).pluck(:title)).to eq(["Bracket", "Task #1"])
    end

    it "starts at Task #1 on a taskless order" do
      order = make_job_order!(owner: owner)
      order.job_tasks.destroy_all
      session_login!(owner)

      post job_order_job_tasks_path(order)
      expect(order.reload.job_tasks.last.title).to eq("Task #1")
    end

    # create now requires sign-in and owner/admin.
    it "redirects a GUEST to login and creates no task" do
      order = order_with_task!
      expect do
        post job_order_job_tasks_path(order)
      end.not_to(change { order.reload.job_tasks.count })

      expect(response).to redirect_to(login_path)
    end

    it "refuses a signed-in stranger (no_permission redirect) and creates no task" do
      order = order_with_task!
      session_login!(other)
      expect do
        post job_order_job_tasks_path(order)
      end.not_to(change { order.reload.job_tasks.count })

      expect(response).to redirect_to(new_job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.no_permission"))
    end

    it "lets the owner and an admin append a task" do
      order = order_with_task!
      [owner, admin].each do |user|
        session_login!(user)
        expect { post job_order_job_tasks_path(order) }.to change { order.reload.job_tasks.count }.by(1)
      end
    end

    it "404s for a task route on a soft-deleted order" do
      order = order_with_task!
      order.update!(is_deleted: true)
      session_login!(owner)
      expect { post job_order_job_tasks_path(order) }.not_to(change { order.job_tasks.count })
      expect(response).to have_http_status(:not_found)
    end

    it "404 (RecordNotFound) for an unknown job order" do
      session_login!(owner)
      post "/job_orders/999_999_999/task"
      expect(response).to have_http_status(:not_found)
    end
  end

  # ------------------------------------------------------------- GET edit

  describe "GET /job_orders/:job_order_id/task/:id/edit", mutant_expression: "JobTasksController#edit" do
    it "renders wizard step 1 (order type) for the owner" do
      order = order_with_task!
      task = order.job_tasks.first
      session_login!(owner)

      get wizard_path_for(order, task, 1)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("New Job Task (Step 1/4)")
      expect(response.body).to include("Job Type (required)*")
      expect(response.body).to include("Next Step")
      expect(response.body).to include('name="job_task[job_type_id]"')
      # The Design Services type is excluded from the select…
      ds = JobType.find_by!(name: "Design Services")
      expect(response.body).not_to include("<option value=\"#{ds.id}\"")
      # …but its description card still renders.
      expect(response.body).to include("job_type_#{ds.id}_description")
    end

    it "renders the service step (2) with the task's job type" do
      order = order_with_task!
      task = order.job_tasks.first
      task.update!(job_type: JobType.find_by!(name: "3D Print"))
      session_login!(owner)

      get wizard_path_for(order, task, 2)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("New Job Task (Step 2/4)")
      expect(response.body).to match(/<input[^>]*name="step"[^>]*value="3"/)
    end

    it "renders the options step (3) even with no seeded options" do
      order = order_with_task!
      task = order.job_tasks.first
      task.update!(job_type: JobType.find_by!(name: "3D Print"))
      session_login!(owner)

      get wizard_path_for(order, task, 3)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("New Job Task (Step 3/4)")
    end

    it "renders the submission step (4)" do
      order = order_with_task!
      task = order.job_tasks.first
      session_login!(owner)

      get wizard_path_for(order, task, 4)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("New Job Task (Step 4/4)")
      expect(response.body).to match(/<input[^>]*name="step"[^>]*value="5"/)
      expect(response.body).to include("Add Another Task")
    end

    it "redirects unknown step numbers to the order page" do
      order = order_with_task!
      task = order.job_tasks.first
      session_login!(owner)

      get wizard_path_for(order, task, 99)
      expect(response).to redirect_to(job_order_path(order))
    end

    it "404 (JobType.find(nil) → RecordNotFound) for step 2 on a task without a job type" do
      order = order_with_task!
      task = order.job_tasks.first
      session_login!(owner)

      get wizard_path_for(order, task, 2)
      expect(response).to have_http_status(:not_found)
    end

    # edit requires sign-in and owner/staff/admin.
    it "refuses a non-owner regular user (no_permission redirect)" do
      order = order_with_task!
      session_login!(other)
      get wizard_path_for(order, order.job_tasks.first, 1)
      expect(response).to redirect_to(new_job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.no_permission"))
      expect(response.body).not_to include("New Job Task (Step 1/4)")
    end

    it "redirects a GUEST to login" do
      order = order_with_task!
      path = wizard_path_for(order, order.job_tasks.first, 1)
      get path
      expect(response).to redirect_to(login_path(back_to: path))
    end

    it "renders the wizard for staff" do
      order = order_with_task!
      session_login!(staff)
      get wizard_path_for(order, order.job_tasks.first, 1)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("New Job Task (Step 1/4)")
    end

    it "renders the Design Services specialization from the template (step ignored)" do
      order = order_with_task!
      task = order.job_tasks.first
      task.update!(job_type: JobType.find_by!(name: "Design Services"))
      session_login!(owner)

      get wizard_path_for(order, task, 1)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Create Job Order")
      expect(response.body).to include('name="comments"')
      expect(response.body).to match(/<input[^>]*name="step"[^>]*value="5"/)
    end

    it "404s when the task belongs to a different order (RecordNotFound)" do
      order = order_with_task!
      foreign_task = order_with_task!(
        owner_user: owner, title: "Task #1"
      ).job_tasks.first

      session_login!(owner)
      get wizard_path_for(order, foreign_task, 1)
      expect(response).to have_http_status(:not_found)
    end

    it "404s for an unknown job order" do
      order = order_with_task!
      session_login!(owner)
      get "/job_orders/999_999_999/task/#{order.job_tasks.first.id}/edit"
      expect(response).to have_http_status(:not_found)
    end
  end

  # ------------------------------------------------------------- PATCH update

  describe "PATCH /job_orders/:job_order_id/task/:id (update)", mutant_expression: "JobTasksController#update" do
    # The owner gate is the FIRST thing in the action: only the order owner or
    # an admin may update; everyone else is told the order "hasn't been found"
    # and redirected to the client index.
    it "bounces non-owners (signed users) with the not-found redirect and changes nothing" do
      order = order_with_task!
      task = order.job_tasks.first

      session_login!(other)
      patch job_order_job_task_path(order, task),
            params: { step: "1", job_task: { job_type_id: JobType.find_by!(name: "3D Print").id } }

      # the shared gate now bounces strangers before the action
      expect(response).to redirect_to(new_job_orders_path)
      expect(flash[:alert])
        .to eq(I18n.t("job_orders.alerts.no_permission"))
      expect(task.reload.job_type).to be_nil
    end

    it "redirects guests to login" do
      order = order_with_task!
      task = order.job_tasks.first
      patch job_order_job_task_path(order, task),
            params: { step: "1", job_task: { job_type_id: JobType.find_by!(name: "3D Print").id } }
      expect(response).to redirect_to(login_path)
      expect(task.reload.job_type).to be_nil
    end

    context "as the owner" do
      before { session_login!(owner) }

      it "advances to the next wizard step after setting the job type" do
        order = order_with_task!
        task = order.job_tasks.first

        patch job_order_job_task_path(order, task),
              params: { step: "1", job_task: { job_type_id: JobType.find_by!(name: "3D Print").id } }

        expect(response)
          .to redirect_to(wizard_path_for(order, task, 2))
        expect(task.reload.job_type.name).to eq("3D Print")
      end

      it "records a chat message from #comments (sender = the owner)" do
        order = order_with_task!
        task = order.job_tasks.first

        expect do
          patch job_order_job_task_path(order, task),
                params: { step: "1", comments: "Please use the resin printer" }
        end.to change { order.reload.chat_messages.count }.by(1)

        message = order.chat_messages.last
        expect(message.message).to eq("Please use the resin printer")
        expect(message.sender).to eq(owner)
      end

      it "forwards to step 3 from step 2" do
        order = order_with_task!
        task = order.job_tasks.first
        task.update!(job_type: JobType.find_by!(name: "3D Print"))

        patch job_order_job_task_path(order, task), params: { step: "2" }
        expect(response).to redirect_to(wizard_path_for(order, task, 3))
      end

      it "saves the submitted task in a draft state and back to the order page" do
        order = order_with_task!
        task = order.job_tasks.first

        patch job_order_job_task_path(order, task), params: { step: "2", save_draft: "true" }
        expect(response).to redirect_to(job_order_path(order))
        expect(status_names(order)).to eq(["Draft"])
      end

      it "spawns 'Task #N+1' when the form asks for another task" do
        order = order_with_task!
        task = order.job_tasks.first

        patch job_order_job_task_path(order, task),
              params: { step: "4", add_another: "true" }
        expect(response).to have_http_status(:redirect)
        new_task = order.reload.job_tasks.last
        expect(new_task.title).to eq("Task #2")
        expect(response).to redirect_to(wizard_path_for(order, new_task, 1))
      end

      context "step 3 task options" do
        def usable_option!
          option = JobOption.create!(name: "Expedited Processing", fee: 7.5)
          option.job_types << JobType.find_by!(name: "3D Print")
          option
        end

        it "persists selected options (array form, like the checkbox form post)" do
          order = order_with_task!
          task = order.job_tasks.first
          task.update!(job_type: JobType.find_by!(name: "3D Print"))
          option = usable_option!

          patch job_order_job_task_path(order, task), params: {
            step: "3",
            job_task: { job_task_options_attributes: [{ job_option_id: option.id }] }
          }

          expect(response).to redirect_to(wizard_path_for(order, task, 4))
          expect(task.reload.job_options).to contain_exactly(option)
        end

        it "replaces deselected options (and their quote options) when re-submitting step 3" do
          option = JobOption.create!(name: "Expedited Processing", fee: 7.5)
          option.job_types << JobType.find_by!(name: "3D Print")
          later_option = JobOption.create!(name: "Polish", fee: 9.0)
          later_option.job_types << JobType.find_by!(name: "3D Print")

          order = order_with_task!
          task = order.job_tasks.first
          task.update!(job_type: JobType.find_by!(name: "3D Print"))
          task.job_task_options.create!(job_option: option)
          task.build_job_task_quote(price: 5).save!
          task.job_task_quote.job_task_quote_options.create!(job_option: option, price: 1)

          patch job_order_job_task_path(order, task), params: {
            step: "3",
            job_task: { job_task_options_attributes: [{ job_option_id: later_option.id }] }
          }

          expect(task.reload.job_options).to contain_exactly(later_option)
          # The deselected option's quote line was removed along with it.
          expect(task.job_task_quote.job_task_quote_options).to be_empty
        end

        it "keeps unsubmitted options at other steps (destroy guard is step-3 only)" do
          option = JobOption.create!(name: "Expedited Processing", fee: 7.5)
          option.job_types << JobType.find_by!(name: "3D Print")

          order = order_with_task!
          task = order.job_tasks.first
          task.update!(job_type: JobType.find_by!(name: "3D Print"))
          task.job_task_options.create!(job_option: option)

          patch job_order_job_task_path(order, task), params: { step: "4" }
          expect(task.reload.job_options).to contain_exactly(option)
        end
      end

      # The database refuses a stored file name that starts with an order id (a check constraint, undone with the test
      # transaction), so renaming the files fails after the step's writes: none of them may be kept.
      it "stores no file or option of the step when a file cannot be renamed" do
        option = JobOption.create!(name: "Expedited Processing", fee: 7.5)
        option.job_types << JobType.find_by!(name: "3D Print")
        order = order_with_task!
        task = order.job_tasks.first
        task.update!(job_type: JobType.find_by!(name: "3D Print"))
        ActiveRecord::Base.connection.execute(
          "ALTER TABLE active_storage_blobs ADD CONSTRAINT refuse_prefixed_names_in_spec " \
          "CHECK (filename !~ '^[0-9]+_') NOT VALID"
        )

        patch job_order_job_task_path(order, task),
              params: { step: "3", job_task: { user_files: [FilesTestHelper.stl],
                                               job_task_options_attributes: [{ job_option_id: option.id }] } }

        expect(response).to have_http_status(:internal_server_error)
        expect(task.reload.user_files).not_to be_attached
        expect(task.job_task_options).to be_empty
      end

      it "attaches an allowed user file (STL) and jumps to step 3" do
        order = order_with_task!
        task = order.job_tasks.first

        patch job_order_job_task_path(order, task),
              params: { step: "2", job_task: { user_files: [FilesTestHelper.stl] } }

        expect(response).to redirect_to(wizard_path_for(order, task, 3))
        # JobTask#set_filename prefixes the stored name with the order id
        expect(task.reload.user_files.map { |f| f.filename.to_s })
          .to eq(["#{order.id}_#{FilesTestHelper.stl_name}"])
      end

      it "bounces a disallowed file (MP4) back to the step with the validation copy" do
        order = order_with_task!
        task = order.job_tasks.first

        patch job_order_job_task_path(order, task),
              params: { step: "2", job_task: { user_files: [FilesTestHelper.mp4] } }

        expect(response)
          .to redirect_to(wizard_path_for(order, task, 2))
        expect(task.reload.user_files).to be_empty
        expect(flash[:alert]).to include("User files file should be one of")
      end

      it "submits for approval on the final step (STAFF_APPROVAL + mail + notice)" do
        order = order_with_task!
        task = order.job_tasks.first
        task.update!(job_type: JobType.find_by!(name: "3D Print"))

        expect do
          patch job_order_job_task_path(order, task),
                params: { step: "4", comments: "done" }
        end.to change { ActionMailer::Base.deliveries.size }.by(1)

        expect(response).to redirect_to(job_order_path(order))
        expect(flash[:notice])
          .to eq(I18n.t("job_orders.alerts.job_order_submitted_for_approval"))
        expect(status_names(order)).to eq(["Draft", "Waiting for Staff Approval"])
        expect(order.job_order_statuses.last.user).to eq(owner)
        expect(ActionMailer::Base.deliveries.last.subject)
          .to eq("A new Job Order has been submitted")
        expect(ActionMailer::Base.deliveries.last.to).to eq(["makerspace@uottawa.ca"])
      end

      it "does not take the submit lock or say anything for an order already past Draft (step 4 edit)" do
        order = order_with_task!(status_key: :staff_approval)
        task = order.job_tasks.first
        task.update!(job_type: JobType.find_by!(name: "3D Print"))
        expect_any_instance_of(JobOrder).not_to receive(:transition!)

        patch job_order_job_task_path(order, task), params: { step: "4" }

        expect(flash[:alert]).to be_nil
        expect(flash[:notice]).to be_nil
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries).to be_empty
        expect(status_names(order)).to eq(["Waiting for Staff Approval"])
      end

      it "writes one status row and sends one mail when the same order is submitted twice" do
        order = order_with_task!
        task = order.job_tasks.first
        task.update!(job_type: JobType.find_by!(name: "3D Print"))

        2.times { patch job_order_job_task_path(order, task), params: { step: "4" } }

        expect(status_names(order)).to eq(["Draft", "Waiting for Staff Approval"])
        expect(ActionMailer::Base.deliveries.size).to eq(1)
        expect(flash[:alert]).to be_nil # the second request is a quiet no-op
      end

      it "sends nothing when the order left Draft on another connection after this request loaded it" do
        order = order_with_task!
        task = order.job_tasks.first
        task.update!(job_type: JobType.find_by!(name: "3D Print"))
        locks = 0 # the first lock is the task update's (apply_owner_change!), the second the submit transition's
        allow_any_instance_of(JobOrder).to receive(:lock!).and_wrap_original do |m, *args, &blk|
          locks += 1
          if locks == 2
            JobOrderStatus.create!(job_order_id: order.id, job_status: JobStatus.staff_approval, user: owner)
          end
          m.call(*args, &blk)
        end
        # the pre-check saw Draft (the lock-free read); the lock then finds the other connection's row
        refusals = []
        allow_any_instance_of(JobOrder).to receive(:transition!).and_wrap_original do |m, *args, **kwargs, &blk|
          m.call(*args, **kwargs, &blk).tap { |result| refusals << result.reason }
        end

        patch job_order_job_task_path(order, task), params: { step: "4" }

        expect(refusals).to eq([:wrong_state])
        expect(status_names(order)).to eq(["Draft", "Waiting for Staff Approval"]) # only the other connection's row
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries).to be_empty
        expect(flash[:notice]).to be_nil
        expect(flash[:alert]).to be_nil # :wrong_state: already submitted, a no-op
      end

      it "submits an order with several tasks reading their job types in one query" do
        order = order_with_task!
        print_type = JobType.find_by!(name: "3D Print")
        (2..5).each { |n| order.job_tasks.create!(title: "Task ##{n}", job_type: print_type) }
        task = order.job_tasks.first
        task.update!(job_type: print_type)
        job_type_selects = []
        callback = ->(*, payload) { job_type_selects << payload[:sql] if payload[:sql].match?(/\ASELECT .*FROM "job_types"/m) }

        ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
          patch job_order_job_task_path(order, task), params: { step: "4" }
        end

        expect(status_names(order)).to eq(["Draft", "Waiting for Staff Approval"])
        expect(job_type_selects.size).to be <= 2 # the step's own task update, and one preload for the order's tasks
      end

      it "says why, sends no mail and adds no row when the transition is refused (busy)" do
        order = order_with_task!
        task = order.job_tasks.first
        task.update!(job_type: JobType.find_by!(name: "3D Print"))
        locks = 0 # the first lock is the task update's, the second the submit transition's
        allow_any_instance_of(JobOrder).to receive(:lock!).and_wrap_original do |m, *args, &blk|
          locks += 1
          raise ActiveRecord::LockWaitTimeout if locks == 2

          m.call(*args, &blk)
        end

        patch job_order_job_task_path(order, task), params: { step: "4" }

        expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.status_change.busy"))
        expect(flash[:notice]).to be_nil
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries).to be_empty
        expect(status_names(order)).to eq(["Draft"])
      end

      # N+1 pinned
      it "stays a Draft when ANOTHER task is still incomplete (submit silently skipped)" do
        order = order_with_task!
        order.job_tasks.create!(title: "Task #2")
        task = order.job_tasks.find_by(title: "Task #1")
        task.update!(job_type: JobType.find_by!(name: "3D Print"))

        expect do
          patch job_order_job_task_path(order, task), params: { step: "4" }
        end.not_to(change { ActionMailer::Base.deliveries.size })

        expect(response).to redirect_to(job_order_path(order))
        expect(flash[:notice]).to be_nil
        expect(status_names(order)).to eq(["Draft"])
      end

      it "does not re-submit when the order already left Draft (status guard)" do
        order = order_with_task!(status_key: :staff_approval)
        task = order.job_tasks.first
        task.update!(job_type: JobType.find_by!(name: "3D Print"))

        expect do
          patch job_order_job_task_path(order, task), params: { step: "4" }
        end.not_to(change { ActionMailer::Base.deliveries.size })
        expect(status_names(order)).to eq(["Waiting for Staff Approval"])
        perform_enqueued_jobs
        expect(ActionMailer::Base.deliveries).to be_empty
      end

      it "treats a Design Services task type as a submission too (any step)" do
        order = order_with_task!
        task = order.job_tasks.first

        expect do
          patch job_order_job_task_path(order, task),
                params: { step: "1", job_task: { job_type_id: JobType.find_by!(name: "Design Services").id } }
        end.to change { ActionMailer::Base.deliveries.size }.by(1)

        expect(response).to redirect_to(job_order_path(order))
        expect(status_names(order)).to eq(["Draft", "Waiting for Staff Approval"])
      end
    end

    context "as an admin (may update other users' orders)" do
      before { session_login!(admin) }

      it "updates someone else's task" do
        order = order_with_task!
        task = order.job_tasks.first

        patch job_order_job_task_path(order, task),
              params: { step: "1", job_task: { job_type_id: JobType.find_by!(name: "Laser Cut").id } }
        expect(response).to redirect_to(wizard_path_for(order, task, 2))
        expect(task.reload.job_type.name).to eq("Laser Cut")
      end
    end

    it "404s (RecordNotFound) when the task id is unknown" do
      order = order_with_task!
      session_login!(owner)
      patch job_order_job_task_path(order, id: "987_654_321"), params: { step: "1" }
      expect(response).to have_http_status(:not_found)
    end
  end

  # ------------------------------------------------------------- DELETE destroy

  # destroy requires sign-in and owner/admin. (No Draft-only
  # state guard: owner edits/deletes after submit are intended; after the quote they send
  # the order back to staff and after payment they are refused.)
  describe "DELETE /job_orders/:job_order_id/task/:id (destroy)", mutant_expression: "JobTasksController#destroy" do
    it "lets the owner delete and redirects back to the order page with the flash" do
      order = order_with_task!
      task = order.job_tasks.first
      session_login!(owner)

      expect do
        delete job_order_job_task_path(order, task)
      end.to change(JobTask, :count).by(-1)

      expect(response).to redirect_to(job_order_path(order))
      expect(flash[:notice]).to eq("Task was successfully deleted.")
      expect(JobTask.exists?(task.id)).to be(false)
    end

    it "refuses a stranger and keeps the task" do
      order = order_with_task!
      task = order.job_tasks.first
      session_login!(other)

      expect do
        delete job_order_job_task_path(order, task)
      end.not_to change(JobTask, :count)
      expect(response).to redirect_to(new_job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.no_permission"))
    end

    it "redirects a GUEST to login and keeps the task" do
      order = order_with_task!
      task = order.job_tasks.first

      expect do
        delete job_order_job_task_path(order, task)
      end.not_to change(JobTask, :count)
      expect(response).to redirect_to(login_path)
    end

    it "answers 204 for the JSON API shape" do
      order = order_with_task!
      task = order.job_tasks.first
      session_login!(owner)

      delete job_order_job_task_path(order, task), as: :json
      expect(response).to have_http_status(:no_content)
      expect(JobTask.exists?(task.id)).to be(false)
    end

    it "404s (RecordNotFound) for a task in a DIFFERENT order" do
      order = order_with_task!
      foreign_task = order_with_task!(owner_user: owner).job_tasks.first
      session_login!(owner)

      delete job_order_job_task_path(order, foreign_task)
      expect(response).to have_http_status(:not_found)
      expect(JobTask.exists?(foreign_task.id)).to be(true)
    end
  end
end
