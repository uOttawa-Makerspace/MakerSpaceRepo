class JobOrdersController < SessionsController
  include StaffOnly

  # The customer's answer to a quote (params[:approved]) and the status each one moves the order to.
  USER_DECISION_STATUSES = { "true" => :waiting_processed, "false" => :declined }.freeze

  before_action :no_container, only: :landing

  before_action :current_user
  before_action :signed_in,
                except: %i[
                  user_magic_approval
                  user_magic_approval_confirmation
                  pay
                  landing
                ]
  before_action :ensure_staff,
                only: %w[
                  assign_staff
                  admin
                  settings
                  start_processing
                  processed
                  paid
                  picked_up
                  timeline_modal
                  quote
                  resend_quote_email
                  comments
                ]
  before_action :set_entry_job_types, only: %i[new create]
  before_action :set_job_order,
                only: %w[
                  destroy
                  user_approval
                  start_processing
                  processed
                  paid
                  picked_up
                  timeline_modal
                  quote
                  invoice
                  resend_quote_email
                  comments
                ]

  def index
    @job_orders = []
    @archived_job_orders = []
    @drafts = []
    @user.job_orders.not_deleted.includes(latest_job_order_status: :job_status).order(:id).each do |jo|
      next unless jo.latest_status

      if jo.latest_status.job_status == JobStatus.draft
        @drafts << jo
      else
        @job_orders << jo
      end
    end
    preload_list_rows
    @unread_counts = ChatMessage.unread_counts(@job_orders, current_user)
  end

  def show
    @job_order = JobOrder.find_by(id: params[:id], is_deleted: false)

    if @job_order.nil?
      flash[:alert] = t("job_orders.alerts.job_order_not_found")
      return redirect_to job_orders_path
    end

    unless @job_order.accessible_by?(current_user)
      flash[:alert] = t("job_orders.alerts.no_permission")
      return redirect_to new_job_orders_path
    end

    @job_order.load_status_history
    @staff = User.staff.by_name
    @message = processed_message_text
    mark_chat_read_by_owner
    flash.now[:notice] = t("job_orders.alerts.action_required_scroll_to_timeline") if owner_input_needed?

    @job_tasks = ordered_job_tasks_for_show
    @tasks_missing_information = @job_order.tasks_missing_information(@job_tasks)
    flash_missing_information
  end

  def new
    @job_order = JobOrder.new
  end

  def create
    @job_order = JobOrder.new(job_order_create_params)
    @job_order.user = @user
    # Saved with the order, in its transaction: an order is never stored without its first status and its first task.
    @job_order.job_order_statuses.build(job_status: JobStatus.draft, user: @user)
    @job_task = @job_order.job_tasks.build(
      title: "Task #1",
      # The "Need Design Help" flow starts its task as Design Services
      job_type: params[:redirect_step].to_i == 2 ? JobType.design_services : nil
    )

    if @job_order.save_with_prefixed_file_names
      redirect_to edit_job_order_job_task_path(@job_order, @job_task, step: 1)
    else
      flash.now[:alert] = validation_message(@job_order, "errors.job_orders.create_failed", @job_task)
      render "new"
    end
  end

  def user_magic_approval
    @token = params[:token]
    @job_order = JobOrder.from_approval_token(@token)
    if @job_order &&
         [JobStatus.user_approval, JobStatus.sent_reminder].include?(
           @job_order.latest_status&.job_status # an order without a status is not approvable
         )
      render "job_orders/magic_approval"
    else
      flash[:alert] = t("job_orders.alerts.approval_magic_link_expired")
      redirect_to job_orders_path
    end
  end

  def user_magic_approval_confirmation
    @token = params[:token]
    @job_order = JobOrder.from_approval_token(@token)
    if @job_order
      @status = change_status(
        params[:approved],
        %i[user_approval sent_reminder],
        USER_DECISION_STATUSES,
        actor: @job_order.user,
        approval_token: @token
      )
      notify_user_decision(rendered: true) if @status
      render "job_orders/magic_approval_confirmation"
    else
      flash[:alert] = t("job_orders.alerts.approval_magic_link_expired")
      redirect_to job_orders_path
    end
  end

  def user_approval
    if change_status(params[:approved], %i[user_approval sent_reminder], USER_DECISION_STATUSES)
      notify_user_decision(rendered: false)
      # The team is mailed, the customer's confirmation is dropped.
      warn_customer_not_mailed("job_orders.alerts.customer_not_emailed_deleted")
    end

    redirect_to job_order_path(@job_order.id)
  end

  # One query for the rows and their statuses, one for the users of the rows that name their actor (deleted accounts too: staff see who acted)
  # (JobOrderStatus#actor_shown?); no per-row lookups.
  def timeline_modal
    @statuses = @job_order.job_order_statuses.includes(:job_status).reorder(id: :desc).to_a
    ActiveRecord::Associations::Preloader.new(records: @statuses.select(&:actor_shown?), associations: :display_user).call
    render layout: false
  end

  def quote
    return flash[:alert] = t("errors.job_orders.quote_choice_missing") if params[:approved].blank?

    case params[:approved]
    when "true" then accept_quote
    when "false" then decline_quote
    else
      flash[:alert] = t("errors.job_orders.quote_choice_missing")
      redirect_to_order
    end
  end

  def comments
    if @job_order.update(job_order_params)
      flash[:notice] = t("job_orders.alerts.updated_successfully")
    else
      flash[:alert] = validation_message(@job_order, "errors.job_orders.comments_failed")
    end

    respond_to do |format|
      format.html { redirect_to job_order_path(@job_order.id) }
    end
  end

  def start_processing
    update_status(params[:start_processing], :waiting_processed, { "true" => :being_processed })
  end

  # Being processed -> Completed; a $0 order goes straight on to Paid in the same locked operation (JobOrder#complete!),
  # so it is never left Completed but unpaid. The mail goes out after that operation has committed.
  def processed
    result = requested_completion
    report_status_result(result, rendered: false)
    send_completion_mail(result) if result.ok?

    redirect_to job_order_path(@job_order.id)
  end

  # Marking an order paid tells the customer it is ready for pickup. Only the transition that actually moves the
  # order from Completed to Paid sends it, so a second click, or the zero-total path in #processed, sends nothing more.
  def paid
    if change_status(params[:paid], :completed, { "true" => :paid })
      JobOrderMailer.payment_succeeded(@job_order.id).deliver_later
      warn_customer_not_mailed
    end

    redirect_to job_order_path(@job_order.id)
  end

  def picked_up
    update_status(params[:picked_up], :paid, { "true" => :picked_up })
  end

  # Only while the customer has a live quote: a reminder re-issues the approve link, so one for an order that went
  # back to staff (or moved on) would make an unquoted or spent quote approvable again.
  def resend_quote_email
    sent = @job_order.transition!(from: [JobStatus.user_approval, JobStatus.sent_reminder],
                                  to: JobStatus.sent_reminder, actor: @user)
    if sent.ok?
      send_reminder_email
    else
      flash[:alert] = transition_message(sent)
    end
    redirect_to job_order_path(@job_order.id)
  end

  def destroy
    # One locked operation: the order's Shopify draft (a payable invoice) is settled with the delete, fail closed.
    result = @job_order.soft_delete!(actor: @user)
    if result.ok?
      flash[:notice] = t("job_orders.alerts.deleted")
      redirect_to orders_list_path
    else
      flash[:alert] = t(result.message_key("job_orders.alerts.delete_refused", reasons: JobOrder::TransitionResult::DELETE_REASONS),
                        reference: error_reference)
      # a deleted order has no page to show the message on (set_job_order would replace it)
      redirect_to(result.reason == :order_missing ? orders_list_path : job_order_path(@job_order.id))
    end
  end

  def assign_staff
    @job_order = JobOrder.find_by(id: params[:job_order_id], is_deleted: false)
    refusal = assignment_refusal
    if refusal
      flash[:alert] = refusal
    else
      save_staff_assignment
    end
    redirect_back(fallback_location: job_orders_path)
  end

  def admin
    @staff = User.staff.by_name

    # get all stuff for filtering
    @statuses = JobStatus.where.not(name: "Draft")
    @job_types = JobType.order(:id)

    @job_orders = JobOrder.without_drafts.includes(:display_user, :assigned_staff, latest_job_order_status: :job_status, job_tasks: :job_type)
                       .order(created_at: :desc)
    @expedited_ids = JobOrder.expedited_ids(@job_orders)
    @unread_counts = ChatMessage.unread_by_admin_counts(@job_orders)
  end

  def settings
    # Every job type, group, service and option read once, in id order (an edit is a new row, so it moves last).
    @service_groups_by_type = JobServiceGroup.not_deleted.order(:id).group_by(&:job_type_id)
    @services_by_group = JobService.not_deleted.not_user_created.order(:id).group_by(&:job_service_group_id)
    @options = JobOption.not_deleted.order(:id).preload(:job_types)
    @job_types = JobType.order(:id)
  end

  def invoice
    @tasks = @job_order.invoice_tasks
    render layout: false
  end

  def pay
    @token = params[:token]
    @job_order = JobOrder.from_pay_token(@token)
    if @job_order.nil?
      # expired, invalid, deleted-order, already-retired or legacy links
      flash[:alert] = t("job_orders.alerts.pay_magic_link_expired")
      redirect_to job_orders_path
    elsif (status = @job_order.current_status) == JobStatus.completed # no status (nil): not payable, as below
      link = @job_order.checkout_link(status) # the fresh read just made is the fast path's; a refusal is already reported; the page says the link is unavailable
      if (refusal = pay_refusal(link))
        flash[:alert], path = refusal
        return redirect_to path
      end
      @payment_link = link.value
      # The status may have changed under checkout_link (maybe on another connection): read it again, fresh.
      if @job_order.current_status == JobStatus.completed
        render "job_orders/pay"
      else
        # checkout_link found the invoice out of date and sent the order back to staff (or an owner change did)
        flash[:alert] = t("job_orders.alerts.pay_quote_changed")
        redirect_to job_order_path(@job_order.id)
      end
    else
      flash[:alert] = t("job_orders.alerts.pay_magic_link_expired")
      redirect_to job_order_path(@job_order.id)
    end
  end

  def landing
    render layout: "application"
  end

  private

  # The order's tasks in creation order with everything the order page reads, loaded once. The page shows the
  # service and options only of tasks that have a job type, so those are preloaded for those tasks alone.
  def ordered_job_tasks_for_show
    tasks = @job_order.job_tasks.reorder(:created_at, :id).includes(
      { job_type: :job_service_groups },
      { job_task_options: { option_file_attachment: :blob } },
      { user_files_attachments: :blob },
      { staff_files_attachments: :blob }
    ).to_a
    ActiveRecord::Associations::Preloader.new(
      records: tasks.select(&:job_type),
      associations: [{ job_service: :job_service_group }, :job_options]
    ).call
    tasks
  end

  # The owner opening the order has read every chat message the others sent.
  def mark_chat_read_by_owner
    return unless current_user.id == @job_order.user_id

    @job_order.chat_messages.unread(current_user).update_all(is_read: true) # rubocop:disable Rails/SkipsModelValidations -- one bulk write that flags the messages read, without touching timestamps or callbacks
  end

  # The order waits on the owner, who is the one viewing it.
  def owner_input_needed?
    @job_order.awaiting_owner_input? && @job_order.user_id == current_user.id
  end

  # Names the order's tasks that still lack required information, when there are any.
  def flash_missing_information
    return if @tasks_missing_information.none?

    flash.now[:alert] = "#{t('job_orders.alerts.missing_info')} #{@tasks_missing_information.map(&:title).join(', ')}"
  end

  # The editable "processed" mail text for this order, blank when that row is missing.
  # The staff message typed in the completion modal, only when staff chose to email it.
  def staff_completion_message
    params[:message] if params[:send_email] == "true"
  end

  def processed_message_text
    JobOrderMessage.find_by(name: "processed")&.retrieve_message(@job_order.id)
  end

  # Why the assignment cannot go ahead (nothing is written), or nil when it can.
  def assignment_refusal
    return t("errors.job_orders.assign_order_missing") if @job_order.nil?
    return t("errors.job_orders.assign_not_allowed") unless @user.admin? || @user.id == params[:staff_id].to_i

    t("errors.job_orders.assign_staff_missing") if params[:staff_id].present? && !User.exists?(id: params[:staff_id])
  end

  # An admin who assigns someone else tells them by mail.
  def notify_assigned_staff
    return unless @job_order.assigned_staff.present? && @user.admin? && @job_order.assigned_staff != @user

    JobOrderMailer.staff_assigned(@job_order.id, @job_order.assigned_staff.id).deliver_later
  end

  # The "new" page is also rendered again when create fails, so both actions need it.
  def set_entry_job_types
    @ready_to_make_type = JobType.ready_to_make
    @design_services_type = JobType.design_services
  end

  def save_staff_assignment
    @job_order.assigned_staff_id = params[:staff_id]
    if @job_order.save
      flash[:notice] = assignment_notice
      notify_assigned_staff if @job_order.saved_change_to_assigned_staff_id?
    else
      flash[:alert] = assignment_failure
    end
  end

  # The model's refusal of the assignee (not staff) as it words it; any other failure with the record's messages.
  def assignment_failure
    ErrorSentences.join(@job_order.errors.messages_for(:assigned_staff)).presence ||
      validation_message(@job_order, "errors.job_orders.assign_failed")
  end

  def assignment_notice
    staff = @job_order.assigned_staff
    staff ? t("job_orders.alerts.staff_assigned", name: staff.name) : t("job_orders.alerts.no_staff_assigned")
  end

  # The order the route names (job_order_id on the nested routes, id on destroy; never an id from the query string),
  # looked up once. A missing or deleted order sends the viewer back to the order list; one the viewer may not see
  # is refused.
  def set_job_order
    route = request.path_parameters
    order = JobOrder.not_deleted.find_by(id: route[:job_order_id] || route[:id])
    if order.nil?
      flash[:alert] = t("job_orders.alerts.job_order_not_found")
      redirect_to job_orders_path
    elsif order.accessible_by?(@user)
      @job_order = order
    else
      flash[:alert] = t("job_orders.alerts.no_permission")
      redirect_to new_job_orders_path
    end
  end

  # Customer-facing params: no staff-only fields, no owner (the owner is set to
  # the current user in #create).
  def job_order_create_params
    job_order_params.except(:staff_comments).merge(params.require(:job_order).permit(user_files: []))
  end

  # Staff params (comments action). The owner can never be reassigned.
  def job_order_params
    params.require(:job_order).permit(
      :job_type_id,
      :job_service_group_id,
      :job_service_ids,
      :comments,
      :user_comments,
      :staff_comments,
      job_service_ids: [],
      job_type_id: []
    )
  end

  # Where the order list is for the current user (an admin's is the admin list).
  def orders_list_path
    @user.admin? ? admin_job_orders_path : job_orders_path
  end

  # The drafts' links read their tasks; the submitted orders' rows read each task's job type too.
  def preload_list_rows
    ActiveRecord::Associations::Preloader.new(records: @drafts, associations: :job_tasks).call
    ActiveRecord::Associations::Preloader.new(records: @job_orders, associations: { job_tasks: :job_type }).call
  end

  # The status row the quote or decline form was rendered from. A missing field is 0, which matches no row, so the
  # request is refused as a stale form.
  def form_status_row_id
    params[:status_row_id].to_i
  end

  # The quote form's writes, run by JobOrder#transition! under the order's row lock (the order was reloaded by
  # lock!, so its tasks are read fresh, in id order, with their quote rows and options), ending with the stored
  # names of the staff files it attached. Validation failures and a failed rename raise, which rolls the transition
  # back.
  def apply_quote_params!
    @job_order.job_tasks.includes(:job_task_quote, :job_task_options).each do |task|
      apply_task_quote_params!(task)
    end
    replace_quote_line_items! if params[:job_quote_line_items].present?
    apply_staff_comments
    @job_order.save!
    @job_order.prefix_file_names
  end

  # One task's quote row (price, service quantity and price), then its option prices, then its staff files. The
  # option prices are read from the form first, so every task's preloaded options are read even when a quote row
  # is refused.
  def apply_task_quote_params!(task)
    option_prices = option_prices_for(task)
    job_task_quote = task.job_task_quote || task.build_job_task_quote
    job_task_quote.assign_attributes(quote_amounts_for(task))
    job_task_quote.save!

    apply_option_prices!(job_task_quote, option_prices)
    attach_staff_files(task)
  end

  # The task's price and service quantity, blank as 0, and its service price. A blank service price stays blank
  # (not 0): a free service is entered as 0, and a missing price refuses the quote.
  def quote_amounts_for(task)
    {
      price: params["job_task_quote_price_#{task.id}"].presence || 0.0,
      service_quantity: params["task_#{task.id}_service_qty"].presence || 0.0,
      service_price: params["task_#{task.id}_service_price"].presence
    }
  end

  # The price the form filled in for each of the task's options, as { job_option_id => price }; an option left
  # blank is absent, so it keeps what it had.
  def option_prices_for(task)
    task.job_task_options.map(&:job_option_id)
        .index_with { |job_option_id| params["task_#{task.id}_option_price_#{job_option_id}"] }.compact_blank
  end

  def apply_option_prices!(job_task_quote, option_prices)
    option_prices.each do |job_option_id, price|
      qt_option = job_task_quote.job_task_quote_options.find_or_initialize_by(job_option_id: job_option_id)
      qt_option.price = price
      qt_option.save!
    end
  end

  def attach_staff_files(task)
    files = params["task_#{task.id}_staff_files"]
    return if files.blank?

    files.each { |file| attach_staff_file(task, file) }
  end

  # A refused file is remembered for the alert shown once the quote is saved. The task is read again so the refused
  # file is not offered again with the next one.
  def attach_staff_file(task, file)
    return if task.staff_files.attach(file)

    refused_staff_files << [file.try(:original_filename) || file.to_s, task.errors.full_messages]
    task.reload
  end

  def refused_staff_files
    @refused_staff_files ||= []
  end

  # Adds the refused staff files to the alert of a saved quote, after the notices of the quote itself.
  def alert_refused_staff_files
    return if refused_staff_files.empty?

    names = refused_staff_files.map(&:first).to_sentence
    reasons = ErrorSentences.join(refused_staff_files.flat_map(&:last))
    refused = t("job_orders.alerts.staff_files_refused", files: names, reasons: reasons)
    flash[:alert] = [flash[:alert], refused].compact.join(" ")
  end

  # The sent line items replace the order's; a row with neither a description nor a price is skipped.
  def replace_quote_line_items!
    @job_order.job_quote_line_items.destroy_all

    params[:job_quote_line_items].each_value do |item_params|
      desc = item_params[:description].to_s.strip
      price = item_params[:price].to_s.strip

      next if desc.blank? && price.blank?

      @job_order.job_quote_line_items.create!(description: desc, price: price.presence || 0.0)
    end
  end

  # one scalar read from job_order; its other keys are not this action's to permit, so none is logged unpermitted
  def apply_staff_comments
    fields = params[:job_order]
    staff_comments = fields[:staff_comments] if fields.is_a?(ActionController::Parameters)
    @job_order.staff_comments = staff_comments if staff_comments.is_a?(String) && staff_comments.present?
  end

  # ACCEPT JOB. The prices and the new status are one transition: its own transaction, row lock first
  # (concurrent re-quotes serialize; the status is read under the lock, and a paid order is refused there,
  # the new quote's draft rule voiding any live Shopify draft (fail closed: if it cannot be deleted
  # nothing is written: no price, status or email). A refusal is reported by the model, once.
  def accept_quote
    result = @job_order.transition!(from: JobOrder.quotable_statuses, to: JobStatus.user_approval,
                                    actor: @user, expected_status_row_id: form_status_row_id) { apply_quote_params! }
    return refuse_quote(result, requote: true) unless result.ok?

    # After the commit: the chat message's notification must not be enqueued by a quote that is rolled back, and
    # the quote mail is queued, so a mail failure can neither undo nor hide a quote whose old Shopify draft is
    # already deleted. The mail job retries transient errors.
    post_user_comment
    queue_quote_mail
    notice_status_updated
    alert_refused_staff_files
    redirect_to_order
  end

  def queue_quote_mail
    JobOrderMailer.send_job_quote(@job_order.id, false, params[:user_comments]).deliver_later
    warn_customer_not_mailed
  end

  # DECLINE JOB. Never once paid (transition! reads the status under the row lock).
  def decline_quote
    result = @job_order.transition!(from: JobOrder.declinable_statuses, to: JobStatus.declined, actor: @user,
                                    expected_status_row_id: form_status_row_id)
    return refuse_quote(result) unless result.ok?

    post_user_comment
    if deliver_decline_email
      notice_status_updated
      warn_customer_not_mailed
    else
      flash[:alert] = t("job_orders.alerts.decline_recorded_email_failed", reference: error_reference)
    end
    redirect_to_order
  end

  def refuse_quote(result, requote: false)
    flash[:alert] = refusal_alert(result, requote: requote)
    redirect_to job_order_path(@job_order.id)
  end

  def deliver_quote_mail(reminder, comments = nil)
    deliver_after_commit("quote email") { JobOrderMailer.send_job_quote(@job_order.id, reminder, comments) }
  end

  def deliver_decline_email
    deliver_after_commit("decline email") { JobOrderMailer.send_job_declined(@job_order.id) }
  end

  # Sends the mail built by the block; false when it could not be sent. Called only after the change it
  # announces is committed, so ANY error (the mail server refusing it, or a bug in building the mail) is reported
  # with the order id and answered with false: staff must learn the change was saved and the email was not, and
  # the error is reported, not swallowed.
  def deliver_after_commit(operation)
    yield.deliver_now
    true
  rescue StandardError => e
    report_unexpected(e, job_order_id: @job_order.id, operation: operation)
    false
  end

  def send_reminder_email
    return warn_customer_not_mailed if deliver_quote_mail(true)

    flash[:alert] = t("job_orders.alerts.reminder_recorded_email_failed", reference: error_reference)
  end

  # For staff, beside the usual answer of an action whose customer mail ApplicationMailer drops: it was not sent, and
  # nothing failed.
  def warn_customer_not_mailed(key = "job_orders.alerts.no_email_customer_deleted")
    return unless @job_order.display_user&.deleted?

    flash[:alert_yellow] = t(key)
  end

  def notice_status_updated(rendered: false)
    status = @job_order.latest_status.job_status.t_name
    (rendered ? flash.now : flash)[:notice] = t("job_orders.alerts.updated_job_status_to_x", status: status)
  end

  def redirect_to_order
    respond_to do |format|
      format.html { redirect_to job_order_path(@job_order.id) }
    end
  end

  # The customer's comment on a quote or a decline, posted to the order chat. Only after the transition committed:
  # posting the message mails the other participants, which a rolled-back transition must not do.
  def post_user_comment
    return if params[:user_comments].blank?

    @job_order.post_chat_message(params[:user_comments], current_user)
  end

  # The flash for a refused quote / decline. A paid order says so, decided from the status the operation read
  # under its lock (result.status), not from a re-read after the commit; invalid input says what was wrong.
  def refusal_alert(result, requote: false)
    case result.reason
    when :wrong_state
      return t("job_orders.alerts.quote_refused_paid") if JobOrder.money_taken_status?(result.status)
    when :change_invalid
      return "#{t('errors.job_orders.quote_invalid')} #{ERB::Util.html_escape(result.error.message)}"
    when :draft_not_voidable
      return t("job_orders.alerts.requote_draft_order_failed", reference: error_reference) if requote
    end
    transition_message(result)
  end

  # The message for a refused operation, naming what its reason names (the tasks without a service price) and
  # quoting the request's reference for the reasons whose text asks for it.
  def transition_message(result)
    t(result.message_key, reference: error_reference, **result.message_args)
  end

  # The flash and the page to send the customer to when /pay has no link to show for a reason other than Shopify
  # being unreachable (the page says that itself); nil otherwise.
  def pay_refusal(link)
    case link.reason
    when :order_missing then [t("job_orders.alerts.pay_magic_link_expired"), job_orders_path]
    when :invalid_status_row
      [t("job_orders.alerts.pay_send_back_failed", reference: error_reference), job_order_path(@job_order.id)]
    when :service_price_missing then [transition_message(link), job_order_path(@job_order.id)]
    end
  end

  # One status transition through JobOrder#transition! (row lock, source state and approve link checked under it).
  # The statuses are given as JobStatus keys: `from_keys` one or several, `to_keys` the status asked for by each
  # value of the param ("true", and "false" where declining is a choice). A param with no entry asks for nothing.
  # They are resolved only when the request asks for them: a missing row of a status this request does not use
  # never matters. Returns whether the transition was made.
  def change_status(param, from_keys, to_keys, actor: @user, approval_token: nil)
    result = requested_transition(param, from_keys, to_keys, actor: actor, approval_token: approval_token)
    report_status_result(result, rendered: approval_token.present?)
    result.ok?
  end

  def requested_completion
    return JobOrder::TransitionResult.refused(:not_requested) unless params[:completed] == "true"

    @job_order.complete!(by: @user)
  end

  # A $0 order that was paid tells the customer it is ready for pickup (with the staff message when staff chose to
  # send it); any other completed order gets the completion mail only when staff asked for it.
  def send_completion_mail(result)
    delivery = completion_mail(result)
    return unless delivery

    delivery.deliver_now
    warn_customer_not_mailed
  end

  # The mail of a completion, nil when none goes out.
  def completion_mail(result)
    return JobOrderMailer.payment_succeeded(@job_order.id, staff_completion_message) if result.value == :paid

    JobOrderMailer.send_job_completed(@job_order.id, params[:message]) if params[:send_email] == "true"
  end

  # A staff row action: the status change, then back to the order page.
  def update_status(param, from_keys, to_keys)
    change_status(param, from_keys, to_keys)
    redirect_to job_order_path(@job_order.id)
  end

  def requested_transition(param, from_keys, to_keys, actor:, approval_token:)
    return JobOrder::TransitionResult.refused(:not_requested) unless to_keys.key?(param)

    @job_order.transition!(from: Array.wrap(from_keys).map { |key| JobStatus.fetch(key) },
                           to: JobStatus.fetch(to_keys[param]), actor: actor, approval_token: approval_token)
  end

  # The notice for a made transition; for a refused one the reason, in the alert of the redirect that follows or,
  # for the emailed link's page (it renders instead of redirecting), in @refusal for the page to show.
  def report_status_result(result, rendered:)
    if result.ok?
      notice_status_updated(rendered: rendered)
    else
      @refusal = transition_message(result)
      flash[:alert] = @refusal unless rendered
    end
  end

  # The customer approved or declined the quote (params[:approved], already applied by the transition): staff are
  # told, and the customer gets a confirmation. The decision is saved, so each mail is sent on its own through
  # deliver_after_commit: one failing does not stop the other, each failure is reported under its own operation,
  # and the customer is told the decision was saved but an email could not be sent (in the alert of the redirect, or
  # of the page when it is rendered instead of redirecting).
  def notify_user_decision(rendered:)
    approved = params[:approved] == "true"
    staff_mail = approved ? :send_job_user_approval : :send_job_user_declined
    sent = [
      deliver_after_commit(approved ? "staff approval email" : "staff decline email") do
        JobOrderMailer.public_send(staff_mail, @job_order.id)
      end,
      deliver_after_commit("decision confirmation email") do
        JobOrderMailer.send_job_decision_confirmation(@job_order.id, approved)
      end
    ]
    return if sent.all?

    message = t("job_orders.alerts.decision_saved_email_failed", reference: error_reference)
    (rendered ? flash.now : flash)[:alert] = message
  end
end
