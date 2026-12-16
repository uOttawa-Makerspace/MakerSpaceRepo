# frozen_string_literal: true

require "rails_helper"

# Spec-audit gap closers for job orders (audit mutations M21, M44, M45, M52,
# M53 and the draft-order re-quote). Every example here is killed by the mutation named in its
# comment; see the commit message for the mutation results.
RSpec.describe "JobOrders audit gaps", type: :request,
  mutant_expression: ["JobOrdersController*", "JobTasksController*"] do
  let(:owner) { create(:user, :regular_user) }
  let(:staff) { create(:user, :staff) }

  before do
    seed_job_statuses!
    seed_job_order_message!
    seed_job_types!
    ActionMailer::Base.deliveries.clear
  end

  def status_names(order)
    order.reload.job_order_statuses.order(:id).map { |s| s.job_status&.name }
  end

  def page_text
    Nokogiri::HTML(response.body).text.gsub(/[[:space:]]+/, " ")
  end

  def typed_quoted_order!(status_key)
    order = make_job_order!(owner: owner, status_key: status_key)
    add_quoted_tasks!(order)
    order.job_tasks.update_all(job_type_id: JobType.find_by!(name: "3D Print").id)
    order
  end

  # ------------------------------------------------ customer / staff-facing money

  describe "quote total on the magic approval page (M52)",
    mutant_expression: "JobOrdersController#user_magic_approval" do
    %w[en fr].each do |locale|
      it "shows the exact grand total (58.50) with locale=#{locale}" do
        order = typed_quoted_order!(:user_approval)
        get user_magic_approval_job_orders_path, params: { token: order.approval_token, locale: locale }
        expect(response).to have_http_status(:ok)
        expect(page_text).to include(locale == "fr" ? "Total du devis : 58,50 $" : "Total Quote: $58.50")
      end
    end
  end

  describe "price in the staff details panel of a COMPLETED order (M53)",
    mutant_expression: "JobOrdersController#show" do
    %w[en fr].each do |locale|
      it "shows the exact total (58.50) with locale=#{locale}" do
        order = typed_quoted_order!(:completed)
        session_login!(staff)
        get job_order_path(order), params: { locale: locale }
        expect(response).to have_http_status(:ok)
        expect(page_text).to include(locale == "fr" ? "Price: 58,50 $" : "Price: $58.50")
      end
    end
  end

  # ------------------------------------------------ status skipping (M21)

  # Each action is only valid from ONE status; from every other status it must
  # record nothing and flash the generic update error (no reason
  # is given). Table-driven over all ten statuses.
  describe "status transitions refuse every wrong source state",
    mutant_expression: [
      "JobOrdersController#start_processing",
      "JobOrdersController#processed",
      "JobOrdersController#paid",
      "JobOrdersController#picked_up",
    ] do
    actions = {
      start_processing: { param: "start_processing", from: :waiting_processed },
      processed: { param: "completed", from: :being_processed },
      paid: { param: "paid", from: :completed },
      picked_up: { param: "picked_up", from: :paid }
    }

    actions.each do |action, flow|
      JobOrderSpecHelpers::JOB_STATUS_NAMES.each_key do |state|
        next if state == flow.fetch(:from)

        it "#{action} is refused from #{state}" do
          order = make_job_order!(owner: owner, status_key: state)
          order.job_tasks.create!(title: "Task #1").build_job_task_quote(price: 10).save!
          session_login!(staff)

          expect do
            patch send("job_order_#{action}_path", order), params: { flow.fetch(:param) => "true" }
          end.not_to change(JobOrderStatus, :count)

          expect(status_names(order)).to eq([JobOrderSpecHelpers::JOB_STATUS_NAMES.fetch(state)])
          expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.status_change.wrong_state"))
          expect(flash[:notice]).to be_nil
          expect(ActionMailer::Base.deliveries).to be_empty
        end
      end

      it "#{action} is accepted from #{flow.fetch(:from)} (control)" do
        order = make_job_order!(owner: owner, status_key: flow.fetch(:from))
        order.job_tasks.create!(title: "Task #1").build_job_task_quote(price: 10).save!
        session_login!(staff)

        expect do
          patch send("job_order_#{action}_path", order), params: { flow.fetch(:param) => "true" }
        end.to change(JobOrderStatus, :count).by(1)
        expect(flash[:alert]).to be_nil
      end
    end
  end

  # ------------------------------------------------ upload allowlists (M44, M45)

  describe "user file content-type allowlist",
    mutant_expression: ["JobTasksController#update", "JobOrdersController#create"] do
    let(:disallowed) do
      {
        "a zip archive" => -> { FilesTestHelper.zip },
        "a Windows executable" => -> { FilesTestHelper.exe },
        "a video (mp4)" => -> { FilesTestHelper.mp4 }
      }
    end

    describe "wizard step 2 (JobTask#user_files)", mutant_expression: "JobTasksController#update" do
      it "rejects each disallowed type, attaches nothing and bounces back with the validation copy" do
        disallowed.each do |label, file|
          order = make_job_order!(owner: owner)
          task = order.job_tasks.create!(title: "Task #1")
          session_login!(owner)

          expect do
            patch job_order_job_task_path(order, task),
                  params: { step: "2", job_task: { user_files: [file.call] } },
                  headers: { "HTTP_REFERER" => edit_job_order_job_task_url(order, task, step: 2) }
          end.not_to change(ActiveStorage::Attachment, :count), label

          expect(task.reload.user_files).to be_empty, label
          expect(flash[:alert]).to include("User files file should be one of"), label
        end
      end

      it "still attaches an allowed type (control)" do
        order = make_job_order!(owner: owner)
        task = order.job_tasks.create!(title: "Task #1")
        session_login!(owner)
        patch job_order_job_task_path(order, task), params: { step: "2", job_task: { user_files: [FilesTestHelper.stl] } }
        expect(task.reload.user_files.count).to eq(1)
      end
    end

    describe "POST /job_orders (JobOrder#user_files)", mutant_expression: "JobOrdersController#create" do
      it "refuses to create an order carrying each disallowed type" do
        session_login!(owner)
        disallowed.each do |label, file|
          expect do
            post job_orders_path, params: { job_order: { user_files: [file.call] }, redirect_step: "1" }
          end.not_to change(JobOrder, :count), label
          expect(flash[:alert]).to start_with(I18n.t("errors.job_orders.create_failed")), label
        end
      end
    end
  end

  # ------------------------------------------------ draft re-quote

  # a re-quote deletes the Shopify draft order (its invoice is payable,
  # and the customer approves the new quote first; JobOrder#enter_status!) and clears
  # the id, so the next GET /pay creates a fresh draft with the new total. Fail closed: if the old draft cannot be
  # deleted (error, not configured, already paid/completed on Shopify) the re-quote is
  # refused and nothing changes. A PAID or later order is refused earlier, by the
  # quote's own status rule. A first quote (no draft) is unchanged. The pay
  # path does NOT compare draft totals (taxes make that unsafe).
  describe "Shopify payment link after a re-quote",
    mutant_expression: ["JobOrdersController#quote", "JobOrdersController#pay"] do
    let!(:shopify) { stub_shopify_admin!.tap { |fake| fake.invoice_url = "https://pay.example/old-invoice" } }

    def shopify_ops
      shopify.calls.map { |c| c[:query][/\b(draftOrder\w+|getDraftOrder)\b/] }
    end

    def requote!(order, task, price)
      session_login!(staff)
      patch_quote order, { approved: "true", "job_task_quote_price_#{task.id}" => price.to_s,
                                                   job_order: { staff_comments: "" } }
    end

    def order_with_draft!(status_key: :completed)
      order = make_job_order!(owner: owner, status_key: status_key)
      task = order.job_tasks.create!(title: "Task #1")
      task.build_job_task_quote(price: 29.99, service_price: 0, service_quantity: 0).save!
      # a draft this app created: the id with the fingerprint of the quote it was built from
      order.update_columns(shopify_draft_order_id: "gid://shopify/DraftOrder/9001",
                           shopify_draft_order_fingerprint: JobOrder.find(order.id).quote_fingerprint)
      [order, task]
    end

    it "deletes the old draft on re-quote so the next pay creates a new draft with the new amount" do
      order = make_job_order!(owner: owner, status_key: :completed)
      task = order.job_tasks.create!(title: "Task #1")
      task.build_job_task_quote(price: 29.99, service_price: 0, service_quantity: 0).save!

      get pay_job_orders_path, params: { token: order.pay_token }
      expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")

      shopify.calls.clear
      requote!(order, task, 55)
      expect(status_names(order).last).to eq("Waiting for User Approval")
      expect(order.reload.total_price).to eq(BigDecimal("55"))
      expect(shopify_ops).to eq(%w[draftOrderDelete])
      expect(shopify.calls.last[:variables]).to eq(input: { id: "gid://shopify/DraftOrder/9001" })
      expect(order.shopify_draft_order_id).to be_nil
      order.job_order_statuses.create!(job_status: JobStatus.completed, user: staff)

      shopify.calls.clear
      shopify.draft_id = "gid://shopify/DraftOrder/9002"
      shopify.invoice_url = "https://pay.example/new-invoice"
      get pay_job_orders_path, params: { token: order.pay_token }

      expect(response).to have_http_status(:ok)
      expect(shopify_ops).to include("draftOrderCreate")
      amounts = shopify.calls.first[:variables][:input][:lineItems].map { |l| l[:originalUnitPriceWithCurrency][:amount] }
      expect(amounts).to eq([BigDecimal("55"), 0])
      expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9002")
      expect(response.body).to include("https://pay.example/new-invoice")
      expect(response.body).not_to include("old-invoice")
    end

    # a re-quote always voids the draft, unchanged prices included
    it "deletes the draft when the re-quote leaves the price unchanged too" do
      order, task = order_with_draft!
      requote!(order, task, 29.99)
      expect(status_names(order).last).to eq("Waiting for User Approval")
      expect(shopify_ops).to eq(%w[draftOrderDelete])
      expect(order.reload.shopify_draft_order_id).to be_nil
    end

    it "replaces the draft when money moves between line items without changing the total" do
      order, task = order_with_draft!
      session_login!(staff)
      # 29.99 base before; after: 19.99 base + 10 x 1.00 parts = the same 29.99 total
      patch_quote order, { approved: "true", "job_task_quote_price_#{task.id}" => "19.99",
                                                   "task_#{task.id}_service_qty" => "10",
                                                   "task_#{task.id}_service_price" => "1",
                                                   job_order: { staff_comments: "" } }
      expect(order.reload.total_price).to eq(BigDecimal("29.99"))
      expect(shopify_ops).to eq(%w[draftOrderDelete])
      expect(order.shopify_draft_order_id).to be_nil
    end

    it "re-quotes an order whose quote has NULL service_price / service_quantity (no 500)" do
      order, task = order_with_draft!
      task.job_task_quote.update_columns(service_price: nil, service_quantity: nil)
      requote!(order, task, 55)

      expect(response).to redirect_to(job_order_path(order.id))
      expect(status_names(order).last).to eq("Waiting for User Approval")
      expect(order.reload.total_price).to eq(BigDecimal("55"))
      expect(shopify_ops).to eq(%w[draftOrderDelete])
    end

    it "re-quotes an unchanged quote with NULL parts columns (29.99 vs 29.990): the draft is voided, no 500" do
      order, task = order_with_draft!
      task.job_task_quote.update_columns(service_price: nil, service_quantity: nil)
      requote!(order, task, "29.990")

      expect(status_names(order).last).to eq("Waiting for User Approval")
      expect(shopify_ops).to eq(%w[draftOrderDelete])
      expect(order.reload.shopify_draft_order_id).to be_nil
    end

    it "does not build draft line items when the order has no draft (first quote)" do
      order = make_job_order!(owner: owner, status_key: :staff_approval)
      task = order.job_tasks.create!(title: "Task #1")
      expect_any_instance_of(JobOrder).not_to receive(:shopify_draft_order_line_items)
      requote!(order, task, 40)
      expect(status_names(order).last).to eq("Waiting for User Approval")
    end

    it "takes a row lock on the order before reading the status and line items" do
      order, task = order_with_draft!
      expect_any_instance_of(JobOrder).to receive(:lock!).at_least(:once).and_call_original
      requote!(order, task, 55)
      expect(shopify_ops).to eq(%w[draftOrderDelete])
    end

    it "commits nothing and never touches Shopify when the save fails" do
      order, task = order_with_draft!
      statuses_before = status_names(order)
      allow_any_instance_of(JobOrder).to receive(:save!).and_raise(ActiveRecord::RecordInvalid)
      requote!(order, task, 55)

      expect(flash[:alert]).to start_with(I18n.t("errors.job_orders.quote_invalid"))
      expect(shopify.calls).to be_empty
      expect(order.reload.total_price).to eq(BigDecimal("29.99"))
      expect(status_names(order)).to eq(statuses_before)
      expect(order.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
      expect(ActionMailer::Base.deliveries).to be_empty
    end

    it "does not touch Shopify on a first quote (no draft order yet)" do
      order = make_job_order!(owner: owner, status_key: :staff_approval)
      task = order.job_tasks.create!(title: "Task #1")
      requote!(order, task, 40)
      expect(status_names(order).last).to eq("Waiting for User Approval")
      expect(order.reload.total_price).to eq(BigDecimal("40"))
      expect(shopify.calls).to be_empty
      expect(order.shopify_draft_order_id).to be_nil
    end

    it "reports a refused connection to the mail server like a refused mail, and keeps the quote" do
      order, task = order_with_draft!
      allow(JobOrderMailer).to receive(:send_job_quote).and_raise(Errno::ECONNREFUSED)
      allow(Rails.error).to receive(:report)

      requote!(order, task, 55)
      expect(response).to redirect_to(job_order_path(order.id))
      expect(Rails.error).to have_received(:report).with(an_instance_of(Errno::ECONNREFUSED), hash_including(handled: true))
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.quote_saved_email_failed", reference: response.request.request_id.first(8)))
      expect(status_names(order.reload).last).to eq("Waiting for User Approval")
    end

    it "tells staff the quote was saved when building the quote email fails (a bug), and reports it" do
      order, task = order_with_draft!
      allow(JobOrderMailer).to receive(:send_job_quote).and_raise(NoMethodError, "undefined method 'x'")
      allow(Rails.error).to receive(:report)

      requote!(order, task, 55)
      expect(response).to redirect_to(job_order_path(order.id))
      reference = response.request.request_id.first(8)
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.quote_saved_email_failed", reference: reference))
      expect(status_names(order.reload).last).to eq("Waiting for User Approval")
      expect(order.total_price).to eq(BigDecimal("55"))
      expect(Rails.error).to have_received(:report).with(
        an_instance_of(NoMethodError), hash_including(handled: true, context: hash_including(job_order_id: order.id))
      )
    end

    it "keeps the quote committed (and no dangling draft id) when the email fails after the draft was deleted" do
      order, task = order_with_draft!
      allow(JobOrderMailer).to receive(:send_job_quote).and_raise(Net::SMTPFatalError, "smtp down")
      allow(Rails.error).to receive(:report)

      requote!(order, task, 55)
      expect(response).to redirect_to(job_order_path(order.id))
      reference = response.request.request_id.first(8)
      expect(Rails.error).to have_received(:report).with(
        an_instance_of(Net::SMTPFatalError),
        hash_including(handled: true, context: hash_including(job_order_id: order.id, reference: reference))
      )
      expect(flash[:alert]).not_to include("smtp down")
      expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.quote_saved_email_failed", reference: response.request.request_id.first(8)))

      expect(shopify_ops).to eq(%w[draftOrderDelete])
      order.reload
      # committed, and the id of the (deleted) draft is not restored
      expect(status_names(order).last).to eq("Waiting for User Approval")
      expect(order.total_price).to eq(BigDecimal("55"))
      expect(order.shopify_draft_order_id).to be_nil

      order.job_order_statuses.create!(job_status: JobStatus.completed, user: staff)
      shopify.calls.clear
      get pay_job_orders_path, params: { token: order.pay_token }
      expect(response).to have_http_status(:ok)
      expect(shopify_ops).to include("draftOrderCreate")
    end

    describe "pay path with a dangling draft id", mutant_expression: "JobOrdersController#pay" do
      it "clears the id of a draft that no longer exists on Shopify and creates a fresh one" do
        order, = order_with_draft!
        shopify.draft_missing = true
        shopify.calls.clear
        # the fake keeps answering "draftOrder: null" for fetches; creation answers with the new id
        allow(shopify).to receive(:query).and_wrap_original do |m, **kw|
          shopify.draft_missing = false if kw[:query].include?("draftOrderCreate")
          m.call(**kw)
        end
        shopify.draft_id = "gid://shopify/DraftOrder/9003"

        get pay_job_orders_path, params: { token: order.pay_token }

        expect(response).to have_http_status(:ok)
        expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9003")
        expect(shopify_ops).to include("draftOrderCreate")
      end

      it "keeps the id and shows a try-again message (no 500) on a transient Shopify error" do
        order, = order_with_draft!
        shopify.status = 502
        get pay_job_orders_path, params: { token: order.pay_token }

        expect(response).to have_http_status(:ok)
        expect(page_text).to include(I18n.t("job_orders.alerts.payment_link_unavailable"))
        expect(response.body).not_to include("Proceed to the payment page")
        expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
        expect(shopify_ops).not_to include("draftOrderCreate")
      end

      it "shows the try-again message (no 500) when the fetch raises a timeout; the id is kept" do
        order, = order_with_draft!
        allow(shopify).to receive(:query).and_raise(Net::ReadTimeout)
        get pay_job_orders_path, params: { token: order.pay_token }

        expect(response).to have_http_status(:ok)
        expect(page_text).to include(I18n.t("job_orders.alerts.payment_link_unavailable"))
        expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
      end

      it "shows the try-again message (no 500) when creating the first draft answers 502" do
        order = make_job_order!(owner: owner, status_key: :completed)
        order.job_tasks.create!(title: "Task #1").build_job_task_quote(price: 5, service_price: 0, service_quantity: 0).save!
        shopify.status = 502
        get pay_job_orders_path, params: { token: order.pay_token }

        expect(response).to have_http_status(:ok)
        expect(page_text).to include(I18n.t("job_orders.alerts.payment_link_unavailable"))
        expect(order.reload.shopify_draft_order_id).to be_nil
      end

      it "keeps a successfully created draft id when the follow-up fetch times out, and reuses it next time" do
        order = make_job_order!(owner: owner, status_key: :completed)
        order.job_tasks.create!(title: "Task #1").build_job_task_quote(price: 5, service_price: 0, service_quantity: 0).save!
        created = false
        timed_out = false
        allow(shopify).to receive(:query).and_wrap_original do |m, **kw|
          if kw[:query].include?("getDraftOrder") && created && !timed_out
            timed_out = true
            raise Net::ReadTimeout
          end
          created = true if kw[:query].include?("draftOrderCreate")
          m.call(**kw)
        end

        get pay_job_orders_path, params: { token: order.pay_token }
        expect(page_text).to include(I18n.t("job_orders.alerts.payment_link_unavailable"))
        expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")

        shopify.calls.clear
        get pay_job_orders_path, params: { token: order.pay_token }
        expect(response.body).to include("https://pay.example/old-invoice")
        expect(shopify_ops).to eq(["getDraftOrder"])
      end

      # Round 2 review 5: the lock-free fast path fetches the (current) draft once; Shopify says it is gone, so the
      # locked path re-checks once and creates one draft
      it "falls back from the fast path to the lock on a gone draft, creates one draft; the view reuses the link" do
        order, = order_with_draft!
        shopify.missing_ids = ["gid://shopify/DraftOrder/9001"]
        shopify.draft_id = "gid://shopify/DraftOrder/9004"
        get pay_job_orders_path, params: { token: order.pay_token }

        expect(shopify_ops).to eq(%w[getDraftOrder getDraftOrder draftOrderCreate getDraftOrder])
        expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9004")
      end

      it "uses the draft another concurrent request already created instead of creating a second one" do
        order, = order_with_draft!
        shopify.missing_ids = ["gid://shopify/DraftOrder/9001"]
        allow_any_instance_of(JobOrder).to receive(:lock!).and_wrap_original do |m, *args, &blk|
          # the other request replaces the dead id just before we take the lock (it stores the id together with
          # the fingerprint of the items it built the draft from, as JobOrder#store_shopify_draft_order_id does)
          JobOrder.where(id: order.id).update_all(
            shopify_draft_order_id: "gid://shopify/DraftOrder/9777",
            shopify_draft_order_fingerprint: JobOrder.find(order.id).quote_fingerprint
          )
          m.call(*args, &blk)
        end
        get pay_job_orders_path, params: { token: order.pay_token }

        expect(response).to have_http_status(:ok)
        expect(shopify_ops).not_to include("draftOrderCreate")
        expect(order.reload.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9777")
        expect(response.body).to include("https://pay.example/old-invoice")
      end
    end

    shared_examples "a refused re-quote" do
      it "changes nothing and tells staff" do
        order, task = order_with_draft!(status_key: status_key)
        statuses_before = status_names(order)
        ActionMailer::Base.deliveries.clear
        break_shopify
        requote!(order, task, 55)

        expect(response).to redirect_to(job_order_path(order.id))
        expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.requote_draft_order_failed", reference: error_reference))
        expect(order.reload.total_price).to eq(BigDecimal("29.99"))
        expect(status_names(order)).to eq(statuses_before)
        expect(order.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
        expect(ActionMailer::Base.deliveries).to be_empty
      end

      # the model reports and logs a refusal (JobOrder#refuse_from); the controller does not add a second line
      it "logs the refusal once" do
        order, task = order_with_draft!(status_key: status_key)
        break_shopify
        allow(Rails.logger).to receive(:error)
        requote!(order, task, 55)

        expect(Rails.logger).to have_received(:error).with(/refused/).once
        expect(Rails.logger).not_to have_received(:error).with(/job_orders#quote\] re-quote/)
      end
    end

    context "when Shopify answers non-200 on delete", mutant_expression: "JobOrdersController#quote" do
      let(:status_key) { :completed }
      def break_shopify = (shopify.status = 502)
      it_behaves_like "a refused re-quote"
    end

    context "when the draft cannot be deleted (already completed/paid on Shopify: userErrors)",
      mutant_expression: "JobOrdersController#quote" do
      let(:status_key) { :completed }
      def break_shopify = (shopify.delete_user_errors = [{ "field" => "id", "message" => "completed" }])
      it_behaves_like "a refused re-quote"
    end

    context "when the draft no longer exists on Shopify (getDraftOrder says null)",
      mutant_expression: "JobOrdersController#quote" do
      it "proceeds, clears the dead id (delete found nothing, one fetch says gone) and commits the re-quote" do
        order, task = order_with_draft!
        shopify.draft_missing = true
        shopify.delete_user_errors = [{ "field" => "id", "message" => "Draft order not found" }]
        requote!(order, task, 55)
        expect(shopify_ops).to eq(%w[draftOrderDelete getDraftOrder])

        expect(status_names(order).last).to eq("Waiting for User Approval")
        expect(order.reload.total_price).to eq(BigDecimal("55"))
        expect(order.shopify_draft_order_id).to be_nil
      end

      it "refuses when the delete reports userErrors and the fetch finds the draft (completed/paid)" do
        order, task = order_with_draft!
        shopify.delete_user_errors = [{ "field" => "id", "message" => "cannot delete a completed draft order" }]
        requote!(order, task, 55)

        expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.requote_draft_order_failed", reference: error_reference))
        expect(shopify_ops).to eq(%w[draftOrderDelete getDraftOrder])
        expect(order.reload.total_price).to eq(BigDecimal("29.99"))
        expect(order.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
      end

      it "refuses when the existence check itself fails (fail closed)" do
        order, task = order_with_draft!
        shopify.delete_returns_nothing = true
        allow(shopify).to receive(:query).and_wrap_original do |m, **kw|
          kw[:query].include?("draftOrderDelete") ? m.call(**kw) : (raise "boom")
        end
        requote!(order, task, 55)

        expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.requote_draft_order_failed", reference: error_reference))
        expect(order.reload.total_price).to eq(BigDecimal("29.99"))
        expect(order.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
      end
    end

    context "when Shopify is not configured / the session raises", mutant_expression: "JobOrdersController#quote" do
      let(:status_key) { :completed }
      def break_shopify = allow(ShopifyAPI::Clients::Graphql::Admin).to(receive(:new).and_raise("not configured"))
      it_behaves_like "a refused re-quote"
    end

    # refused before any write, by the quote's own status rule (not the Shopify helper)
    context "when the order is already PAID", mutant_expression: "JobOrdersController#quote" do
      it "changes nothing, never touches Shopify and tells staff the order is paid" do
        order, task = order_with_draft!(status_key: :paid)
        statuses_before = status_names(order)
        requote!(order, task, 55)

        expect(response).to redirect_to(job_order_path(order.id))
        expect(flash[:alert]).to eq(I18n.t("job_orders.alerts.quote_refused_paid"))
        expect(order.reload.total_price).to eq(BigDecimal("29.99"))
        expect(status_names(order)).to eq(statuses_before)
        expect(order.shopify_draft_order_id).to eq("gid://shopify/DraftOrder/9001")
        expect(shopify.calls).to be_empty
        expect(ActionMailer::Base.deliveries).to be_empty
      end
    end
  end
end
