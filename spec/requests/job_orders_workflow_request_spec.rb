# frozen_string_literal: true

require "rails_helper"

# Chunk 11 gap-closer for the job order workflow actions: quote, comments,
# processed, resend_quote_email and the magic-link approval pages.
# Mail is asserted by delivered outcome (recipient + subject).

RSpec.describe "JobOrders workflow", type: :request, mutant_expression: "JobOrdersController*" do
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

  def order_with_task!(status_key: :staff_approval, title: "Task #1")
    make_job_order!(owner: owner, status_key: status_key).tap do |order|
      order.job_tasks.create!(title: title)
    end
  end

  def status_names(order)
    order.reload.job_order_statuses.order(:id).map { |s| s.job_status&.name }
  end

  def error_text
    CGI.unescapeHTML(response.body)
  end

  def quote_params(task, extra = {})
    { approved: "true",
      "job_task_quote_price_#{task.id}" => "124.5",
      "task_#{task.id}_service_qty" => "2",
      "task_#{task.id}_service_price" => "3",
      job_order: { staff_comments: "use the big printer" } }.merge(extra)
  end

  def deliveries
    ActionMailer::Base.deliveries
  end

  # ------------------------------------------------------------- quote

  describe "PATCH quote",
           mutant_expression: ["JobOrdersController#quote",
                               "JobOrdersController#queue_quote_mail",
                               "JobOrdersController#decline_quote"] do
    let!(:order) { order_with_task! }
    let(:task) { order.job_tasks.first }

    it "lets the admin role quote an order (the recorded status user is the admin)" do
      session_login!(admin)
      perform_enqueued_jobs { patch_quote order, quote_params(task) }
      expect(response).to redirect_to(job_order_path(order))
      expect(status_names(order)).to end_with("Waiting for User Approval")
      expect(order.job_order_statuses.last.user).to eq(admin)
      expect(deliveries.last.to).to eq([owner.email])
    end

    it "flashes the generic error for a non-blank junk approved value and changes nothing" do
      session_login!(staff)
      patch_quote order, quote_params(task, approved: "maybe")
      expect(response).to redirect_to(job_order_path(order))
      expect(flash[:alert]).to eq(I18n.t("errors.job_orders.quote_choice_missing"))
      expect(status_names(order)).to eq(["Waiting for Staff Approval"])
      expect(task.reload.job_task_quote).to be_nil
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "stores per-option prices for the task's selected options" do
      option = JobOption.create!(name: "Polish", fee: 1)
      task.job_task_options.create!(job_option: option)
      session_login!(staff)
      patch_quote order, quote_params(task, "task_#{task.id}_option_price_#{option.id}" => "7.25")

      quote_option = task.reload.job_task_quote.job_task_quote_options.first
      expect(quote_option.job_option).to eq(option)
      expect(quote_option.price).to eq(BigDecimal("7.25"))
    end

    it "skips options whose price is blank" do
      option = JobOption.create!(name: "Polish", fee: 1)
      task.job_task_options.create!(job_option: option)
      session_login!(staff)
      patch_quote order, quote_params(task, "task_#{task.id}_option_price_#{option.id}" => "")
      expect(task.reload.job_task_quote.job_task_quote_options).to be_empty
    end

    # Round 4 review 6: staff_comments is optional (strong params with a default), so an absent job_order key is
    # no comment change, not a NoMethodError 500 that rolled the quote back.
    it "quotes without a job_order param (no staff comment change), not a 500" do
      session_login!(staff)
      patch_quote order, { approved: "true", "job_task_quote_price_#{task.id}" => "10" }
      expect(response).to redirect_to(job_order_path(order.id))
      expect(task.reload.job_task_quote.price).to eq(10)
      expect(status_names(order).last).to eq("Waiting for User Approval")
    end

    it "puts the staff note for the customer in the quote email, escaped, and leaves the staff comments out" do
      session_login!(staff)
      perform_enqueued_jobs { patch_quote order, quote_params(task, user_comments: "Supports <b>needed</b>") }

      quote_mail = deliveries.find { |mail| mail.subject.start_with?("Votre commande") }
      body = quote_mail.body.decoded
      expect(body).to include("Note from the staff:", "Note du personnel :", "Supports &lt;b&gt;needed&lt;/b&gt;")
      expect(body).not_to include("<b>needed</b>")
      expect(body).not_to include("use the big printer")
    end

    it "leaves the note block out of the quote email when staff wrote none" do
      session_login!(staff)
      perform_enqueued_jobs { patch_quote order, quote_params(task, user_comments: "") }

      quote_mail = deliveries.find { |mail| mail.subject.start_with?("Votre commande") }
      expect(quote_mail.body.decoded).not_to include("Note from the staff:")
    end

    it "does not overwrite existing staff_comments with a blank value" do
      order.update!(staff_comments: "original note")
      session_login!(staff)
      patch_quote order, quote_params(task, job_order: { staff_comments: "" })
      expect(order.reload.staff_comments).to eq("original note")
    end

    it "keeps the existing line items when no job_quote_line_items param is sent" do
      order.job_quote_line_items.create!(description: "Existing", price: 3)
      session_login!(staff)
      patch_quote order, quote_params(task)
      expect(order.reload.job_quote_line_items.pluck(:description, :price)).to eq([["Existing", BigDecimal("3")]])
    end

    it "records the staff comment of a decline as a chat message and emails the customer" do
      session_login!(staff)
      patch_quote order, { approved: "false", user_comments: "Sorry, we cannot make this" }
      expect(status_names(order)).to end_with("Declined")
      expect(order.chat_messages.last.message).to eq("Sorry, we cannot make this")
      expect(order.chat_messages.last.sender).to eq(staff)
      expect(deliveries.last.to).to eq([owner.email])
      expect(deliveries.last.subject).to eq("Your job ##{order.id} has been declined")
    end

    it "refuses a quote or decline that does not name the status row of its form, and writes nothing" do
      session_login!(staff)
      [quote_params(task), { approved: "false" }].each do |params|
        patch_quote order, params, status_row_id: ""
        expect(response).to redirect_to(job_order_path(order))
        expect(flash[:alert]).to be_present
      end
      expect(status_names(order).count).to eq(1)
      expect(order.chat_messages).to be_empty
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "quotes once when the same form is submitted twice, and a deliberate re-quote from a fresh form still works" do
      session_login!(staff)
      row_id = order.job_order_statuses.reorder(id: :desc).first.id
      patch_quote order, quote_params(task), status_row_id: row_id
      clear_enqueued_jobs
      deliveries.clear
      patch_quote order, quote_params(task), status_row_id: row_id

      expect(status_names(order).count("Waiting for User Approval")).to eq(1)
      perform_enqueued_jobs
      expect(deliveries).to be_empty
      expect(flash[:alert]).to be_present

      fresh_id = order.job_order_statuses.reorder(id: :desc).first.id
      patch_quote order, quote_params(task), status_row_id: fresh_id
      expect(status_names(order).count("Waiting for User Approval")).to eq(2)
    end

    it "declines once when the same form is submitted twice" do
      session_login!(staff)
      row_id = order.job_order_statuses.reorder(id: :desc).first.id
      2.times { patch_quote order, { approved: "false" }, status_row_id: row_id }
      expect(status_names(order).count("Declined")).to eq(1)
    end

    it "renders the current status row in the quote and decline forms" do
      session_login!(staff)
      get job_order_path(order)
      row_id = order.job_order_statuses.reorder(id: :desc).first.id
      expect(Capybara.string(response.body)).to have_css("input[name='status_row_id'][value='#{row_id}']", count: 2, visible: :all)
    end

    it "declines an already declined order only once: no second status row, comment or email" do
      session_login!(staff)
      patch_quote order, { approved: "false", user_comments: "Sorry, we cannot make this" }
      clear_enqueued_jobs
      deliveries.clear
      patch_quote order, { approved: "false", user_comments: "Sorry again" }

      expect(status_names(order).count("Declined")).to eq(1)
      expect(order.chat_messages.pluck(:message)).to eq(["Sorry, we cannot make this"])
      perform_enqueued_jobs
      expect(deliveries).to be_empty
      expect(response).to redirect_to(job_order_path(order))
      expect(flash[:alert]).to be_present
    end

    it "still lets a declined order be quoted again" do
      session_login!(staff)
      patch_quote order, { approved: "false" }
      patch_quote order, quote_params(task)
      expect(status_names(order)).to end_with("Declined", "Waiting for User Approval")
    end

    it "pins what happens to a disallowed staff file: the attach is ignored and the quote still completes" do
      session_login!(staff)
      patch_quote order, quote_params(task, "task_#{task.id}_staff_files" => [FilesTestHelper.mp4])
      expect(response).to redirect_to(job_order_path(order))
      expect(task.reload.staff_files.count).to eq(0)
      expect(status_names(order)).to end_with("Waiting for User Approval")
    end

    # a PAID order is never re-quoted (see
    # job_orders_quote_paid_guard_request_spec); a Draft order can still be
    # quoted.
    it "refuses to re-quote a PAID order: no status row, no customer email" do
      paid = order_with_task!(status_key: :paid)
      session_login!(staff)
      patch_quote paid, quote_params(paid.job_tasks.first)

      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.quote_refused_paid"))
      expect(status_names(paid)).to eq(["Paid (Waiting for Pick-Up)"])
      perform_enqueued_jobs
      expect(deliveries).to be_empty
    end

    it "re-quotes a Draft order" do
      draft = order_with_task!(status_key: :draft)
      session_login!(staff)
      patch_quote draft, quote_params(draft.job_tasks.first)
      expect(status_names(draft)).to eq(["Draft", "Waiting for User Approval"])
    end

    # The round trip the customer takes: the quote mail carries a magic link,
    # which opens the approval page and approves with the owner's login.
    it "emails a magic link that opens the approval page and approves the quote" do
      session_login!(staff)
      perform_enqueued_jobs { patch_quote order, quote_params(task) }
      body = deliveries.last.body.decoded
      token = CGI.unescape(body[/user_magic_approval\?token=([^"&\s]+)/, 1].to_s)
      expect(token).to be_present

      reset! # a different browser: a guest again
      get user_magic_approval_job_orders_path, params: { token: token }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Approve the Quote")

      session_login!(owner)
      patch user_magic_approval_confirmation_job_orders_path, params: { token: token, approved: "true" }
      expect(response.body).to include("Thank You for Approving/Denying the Job Order!")
      expect(status_names(order)).to end_with("Waiting to be Processed")
    end
  end

  # ------------------------------------------------------------- comments

  describe "PATCH comments", mutant_expression: "JobOrdersController#comments" do
    let!(:order) { order_with_task! }

    it "lets the admin role save staff comments" do
      session_login!(admin)
      patch job_order_comments_path(order), params: { job_order: { staff_comments: "admin note" } }
      expect(order.reload.staff_comments).to eq("admin note")
      expect(flash[:notice]).to eq(I18n.t("job_orders.alerts.updated_successfully"))
    end

    # `user_id` is not permitted on the staff comments update
    it "does not let staff reassign the order's owner via a mass-assigned user_id" do
      session_login!(staff)
      original_owner = order.user_id
      patch job_order_comments_path(order), params: { job_order: { user_id: other.id, staff_comments: "kept" } }
      expect(order.reload.user_id).to eq(original_owner)
      expect(order.staff_comments).to eq("kept")
    end

    it "saves the comments and attaches none of the files posted with them" do
      session_login!(staff)
      patch job_order_comments_path(order),
            params: { job_order: { staff_comments: "kept note", staff_files: [FilesTestHelper.stl],
                                   user_files: [FilesTestHelper.stl] } }
      expect(response).to redirect_to(job_order_path(order))
      expect(flash[:notice]).to eq(I18n.t("job_orders.alerts.updated_successfully"))
      order.reload
      expect(order.staff_comments).to eq("kept note")
      expect(order.staff_files.count).to eq(0)
      expect(order.user_files.count).to eq(0)
    end

    it "leaves files already stored on the order as they were" do
      order.staff_files.attach(FilesTestHelper.stl)
      session_login!(staff)
      expect do
        patch job_order_comments_path(order),
              params: { job_order: { staff_comments: "again", staff_files: [FilesTestHelper.stl] } }
      end.not_to(change { order.reload.staff_files.blobs.map(&:id) })
      expect(order.staff_comments).to eq("again")
    end

    it "keeps the stored comments and shows the failure when a file already on the order no longer passes" do
      order.update!(staff_comments: "before")
      order.staff_files.attach(FilesTestHelper.stl)
      order.staff_files.blobs.first.update!(content_type: "image/gif")
      session_login!(staff)
      patch job_order_comments_path(order), params: { job_order: { staff_comments: "after" } }
      expect(response).to redirect_to(job_order_path(order))
      expect(flash[:alert]).to start_with(I18n.t("errors.job_orders.comments_failed"))
      expect(order.reload.staff_comments).to eq("before")
    end

    it "redirects to root with the parameter-missing message when job_order is absent" do
      session_login!(staff)
      patch job_order_comments_path(order)
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq("The form is missing required information (job_order). Reload the page and try again.")
    end
  end

  # ------------------------------------------------------------- processed

  describe "PATCH processed",
           mutant_expression: ["JobOrdersController#processed",
                               "JobOrdersController#send_completion_mail",
                               "JobOrdersController#completion_mail"] do
    let!(:order) { order_with_task!(status_key: :being_processed) }
    let(:task) { order.job_tasks.first }

    before { session_login!(staff) }

    it "does nothing and flashes the generic error when completed is false" do
      patch job_order_processed_path(order), params: { completed: "false" }
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.status_change.not_requested"))
      expect(status_names(order)).to eq(["Currently being Processed"])
    end

    it "does nothing from a wrong status" do
      draft = order_with_task!(status_key: :draft)
      patch job_order_processed_path(draft), params: { completed: "true" }
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.status_change.wrong_state"))
      expect(status_names(draft)).to eq(["Draft"])
    end

    it "lets the admin role complete an order" do
      task.build_job_task_quote(price: 10, service_price: 0, service_quantity: 0).save!
      session_login!(admin)
      patch job_order_processed_path(order), params: { completed: "true" }
      expect(status_names(order)).to end_with("Completed (Waiting for Payment)")
      expect(order.job_order_statuses.last.user).to eq(admin)
    end

    it "answers format.js with a redirect to the order page, as for html" do
      patch job_order_processed_path(order), params: { completed: "true" },
                                             headers: { "ACCEPT" => "text/javascript" }
      expect(response).to redirect_to(job_order_path(order))
      expect(status_names(order)).to end_with("Paid (Waiting for Pick-Up)")
    end

    # a zero-price order is auto-paid and only the payment_succeeded mail goes out;
    # the staff-authored message is included in it when staff chose to send it.
    it "includes the staff message in the payment mail when a zero-price order is auto-paid" do
      task.build_job_task_quote(price: 0, service_price: 0, service_quantity: 0).save!
      patch job_order_processed_path(order),
            params: { completed: "true", send_email: "true", message: "<p>Custom note</p><script>x()</script>" }

      expect(status_names(order)).to end_with("Paid (Waiting for Pick-Up)")
      expect(deliveries.map(&:subject)).to eq(["Your Job Order ##{order.id} is now ready for pickup"])
      expect(deliveries.last.body.encoded).to include("Custom note")
      expect(deliveries.last.body.encoded).not_to include("<script>")
    end

    it "sends the payment mail without a message when a zero-price order is processed without send_email" do
      task.build_job_task_quote(price: 0, service_price: 0, service_quantity: 0).save!
      patch job_order_processed_path(order), params: { completed: "true", message: "<p>Custom note</p>" }

      expect(deliveries.map(&:subject)).to eq(["Your Job Order ##{order.id} is now ready for pickup"])
      expect(deliveries.last.body.encoded).not_to include("Custom note")
    end

    it "auto-pays an order with no quoted tasks at all (total 0)" do
      patch job_order_processed_path(order), params: { completed: "true" }
      expect(order.reload.total_price).to eq(0)
      expect(status_names(order)).to end_with("Paid (Waiting for Pick-Up)")
    end

    it "uses the default 'processed' message template when send_email is set with a blank message" do
      task.build_job_task_quote(price: 12.5, service_price: 0, service_quantity: 0).save!
      patch job_order_processed_path(order), params: { completed: "true", send_email: "true", message: "" }

      mail = deliveries.last
      expect(mail.subject).to eq("Your Job Order ##{order.id} has been completed")
      expect(mail.to).to eq([owner.email])
      expect(mail.bcc).to eq(["uottawa.makerepo@gmail.com"])
      expect(mail.body.encoded).to include("Your print has completed and is now available for pickup!")
      expect(mail.body.encoded).to include("Your order ID is #{order.id}")
    end

    it "sanitizes the custom completion message (script tags are stripped)" do
      task.build_job_task_quote(price: 12.5, service_price: 0, service_quantity: 0).save!
      patch job_order_processed_path(order),
            params: { completed: "true", send_email: "true",
                      message: "<p>Ready</p><script>alert(1)</script>" }

      body = deliveries.last.body.encoded
      expect(body).to include("Ready")
      expect(body).not_to include("<script>")
    end
  end

  # ------------------------------------------------------------- resend_quote_email

  describe "PATCH resend_quote_email",
           mutant_expression: ["JobOrdersController#resend_quote_email",
                               "JobOrdersController#send_reminder_email"] do
    # a reminder is only sent while the customer has a live quote
    # (USER_APPROVAL / SENT_REMINDER); a Draft order gets no reminder row, no mail
    # and its link does not open the approval page.
    it "refuses a Draft order: no reminder row, no mail, no usable link" do
      draft = order_with_task!(status_key: :draft)
      session_login!(staff)
      patch job_order_resend_quote_email_path(draft)

      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.status_change.wrong_state"))
      expect(status_names(draft)).to eq(["Draft"])
      perform_enqueued_jobs
      expect(deliveries).to be_empty

      token = magic_link_token_for(draft)
      reset!
      get user_magic_approval_job_orders_path, params: { token: token }
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
    end

    it "sends the reminder while the order waits for the customer (control)" do
      waiting = order_with_task!(status_key: :user_approval)
      session_login!(staff)
      patch job_order_resend_quote_email_path(waiting)

      expect(status_names(waiting)).to eq(["Waiting for User Approval", "Sent a Quote Reminder"])
      expect(deliveries.last.to).to eq([owner.email])
    end

    it "keeps the recorded reminder, tells staff the email was not sent, and reports the error" do
      waiting = order_with_task!(status_key: :user_approval)
      session_login!(staff)
      allow(JobOrderMailer).to receive(:send_job_quote).and_raise(NoMethodError, "undefined method 'x'")
      allow(Rails.error).to receive(:report)
      patch job_order_resend_quote_email_path(waiting)

      expect(response).to redirect_to(job_order_path(waiting.id))
      reference = response.request.request_id.first(8)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.reminder_recorded_email_failed", reference: reference))
      expect(status_names(waiting)).to eq(["Waiting for User Approval", "Sent a Quote Reminder"])
      expect(Rails.error).to have_received(:report).with(
        an_instance_of(NoMethodError), hash_including(handled: true, context: hash_including(job_order_id: waiting.id))
      )
    end
  end

  # ------------------------------------------------------------- magic links

  describe "GET user_magic_approval", mutant_expression: "JobOrdersController#user_magic_approval" do
    let(:order) { order_with_task!(status_key: :user_approval) }
    let(:expired_flash) { I18n.t("job_orders.alerts.approval_magic_link_expired") }

    it "accepts the SENT_REMINDER state" do
      reminder = order_with_task!(status_key: :sent_reminder)
      get user_magic_approval_job_orders_path, params: { token: magic_link_token_for(reminder) }
      expect(response).to have_http_status(:ok)
    end

    %i[waiting_processed declined completed].each do |status_key|
      it "rejects an order in #{status_key}" do
        other_state = order_with_task!(status_key: status_key)
        get user_magic_approval_job_orders_path, params: { token: magic_link_token_for(other_state) }
        expect(response).to redirect_to(job_orders_path)
        expect(flash[:alert]).to eq(expired_flash)
      end
    end

    it "rejects a well-signed token for an order that does not exist" do
      token = JobOrder.new(id: 99_999_999, user_id: owner.id).generate_token_for(:approval)
      get user_magic_approval_job_orders_path, params: { token: token }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(expired_flash)
    end

    it "rejects a missing token and a token signed for another purpose" do
      get user_magic_approval_job_orders_path
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(expired_flash)

      foreign = Rails.application.message_verifier(:something_else).generate(order.id)
      legacy = Rails.application.message_verifier(:job_order_id).generate(order.id)
      get user_magic_approval_job_orders_path, params: { token: legacy }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(expired_flash)
      get user_magic_approval_job_orders_path, params: { token: foreign }
      expect(response).to redirect_to(job_orders_path)
    end

    # the page opens for any viewer holding the (expiring, owner-bound) token, signed in or not
    it "renders for a signed-in user who is not the owner" do
      session_login!(other)
      get user_magic_approval_job_orders_path, params: { token: magic_link_token_for(order) }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Approve the Quote")
    end

    it "treats an order without any status rows as not approvable (expired-link redirect, no error)" do
      statusless = create(:job_order, user: owner)
      get user_magic_approval_job_orders_path, params: { token: magic_link_token_for(statusless) }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
    end
  end

  describe "PATCH user_magic_approval_confirmation",
    mutant_expression: "JobOrdersController#user_magic_approval_confirmation" do
    let(:order) { order_with_task!(status_key: :user_approval) }
    let(:token) { magic_link_token_for(order) }

    it "approves from the SENT_REMINDER state for a signed-in user" do
      reminder = order_with_task!(status_key: :sent_reminder)
      session_login!(owner)
      patch user_magic_approval_confirmation_job_orders_path,
            params: { token: magic_link_token_for(reminder), approved: "true" }
      expect(status_names(reminder)).to end_with("Waiting to be Processed")
    end

    it "shows the error page with the reason and records nothing for a missing or garbage approved param" do
      session_login!(owner)
      ["maybe", nil].each do |value|
        patch user_magic_approval_confirmation_job_orders_path, params: { token: token, approved: value }.compact
        expect(response).to have_http_status(:ok)
        expect(response.body).to include(I18n.t("errors.job_orders.approval_failed_title"))
        expect(response.body).to include(I18n.t("job_orders.alerts.status_change.not_requested"))
      end
      expect(status_names(order)).to eq(["Waiting for User Approval"])
    end

    it "shows the error page with the reason when the order has moved on, in French when asked" do
      order.job_order_statuses.create!(job_status: JobStatus.waiting_processed, user: owner)
      session_login!(owner)
      patch user_magic_approval_confirmation_job_orders_path(locale: "fr"), params: { token: token, approved: "true" }
      expect(response.body).to include(CGI.escapeHTML(I18n.t("errors.job_orders.approval_failed_title", locale: :fr)))
      expect(response.body).to include(CGI.escapeHTML(I18n.t("job_orders.alerts.status_change.wrong_state", locale: :fr)))
    end

    # the token lookup returns only a live order, so a link for a
    # soft-deleted order gets the invalid-link flash instead of a nil crash
    it "redirects with the invalid-link flash for a soft-deleted order" do
      minted = token
      order.update!(is_deleted: true)
      session_login!(owner)
      patch user_magic_approval_confirmation_job_orders_path, params: { token: minted, approved: "true" }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
    end

    it "shows the invalid-link flash on the approval page for a soft-deleted order" do
      minted = token
      order.update!(is_deleted: true)
      get user_magic_approval_job_orders_path, params: { token: minted }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
    end

    # the recorded actor is always the order's owner, never the visitor
    it "lets a signed-in non-owner approve and records the order owner as the actor, mailing staff and the owner" do
      session_login!(other)
      patch user_magic_approval_confirmation_job_orders_path, params: { token: token, approved: "true" }
      expect(status_names(order)).to end_with("Waiting to be Processed")
      expect(order.job_order_statuses.last.user).to eq(owner)
      expect(deliveries.map(&:to)).to eq([["makerspace@uottawa.ca"], [owner.email]])
    end

    it "redirects with the invalid-link flash when the token is missing" do
      patch user_magic_approval_confirmation_job_orders_path, params: { approved: "true" }
      expect(response).to redirect_to(job_orders_path)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.approval_magic_link_expired"))
    end
  end
end
