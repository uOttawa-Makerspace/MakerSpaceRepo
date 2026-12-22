class JobTasksController < SessionsController
  before_action :signed_in
  before_action :set_job_order_and_task, except: [:create]
  before_action :set_job_order, only: [:create]
  before_action :authorize_order!, only: [:edit]
  before_action :authorize_order_owner!, except: [:edit]

  # create, update and destroy are the customer-side writers of the order's tasks, options, files and services.
  # Each runs its writes inside JobOrder#apply_owner_change!: row lock, the status rule, and a quoted
  # order goes back to staff with its invoice voided.
  def destroy
    outcome = apply_change { @job_task.destroy! }
    return unless outcome

    respond_to do |format|
      format.html do
        flash[:notice] = t("job_orders.alerts.task_deleted") unless outcome == :sent_back
        redirect_to job_order_path(@job_order)
      end
      format.json { head :no_content }
    end
  end

  def create
    return unless apply_change { @job_task = create_next_task! }

    redirect_to edit_job_order_job_task_path(@job_order, @job_task, step: 1)
  end

  def edit
    @step = params[:step].to_i

    if @job_task.design_services?
      @job_type = JobType.find(@job_task.job_type_id)
      @service_groups = JobServiceGroup.not_deleted.where(job_type: @job_type).order(:id)
      return render "job_orders/wizard/service"
    end

    case @step
    when 1
      render "job_orders/wizard/order_type"
    when 2
      @job_type = JobType.find(@job_task.job_type_id)
      @service_groups = JobServiceGroup.not_deleted.where(job_type: @job_type).order(:id)
      render "job_orders/wizard/service"
    when 3
      load_options_step
      render "job_orders/wizard/options"
    when 4
      render "job_orders/wizard/submission"
    else
      redirect_to job_order_path(@job_order)
    end
  end

  def update
    return unless apply_change { apply_task_update! }

    # The wizard's comments are posted to the order chat once the change has committed. They change neither the bill
    # nor the work, so they never send a quoted order back to staff.
    @job_order.post_chat_message(params[:comments], current_user) if params[:comments].present?

    return redirect_to edit_job_order_job_task_path(@job_order, @job_task, step: 1) if params[:add_another] == "true"
    return redirect_to job_order_path(@job_order) if params[:save_draft] == "true"
    return redirect_to edit_job_order_job_task_path(@job_order, @job_task, step: next_step) unless last_step?

    submit_for_approval
    redirect_to job_order_path(@job_order)
  end

  private

  # The wizard step after the one just submitted.
  def next_step
    params[:step].to_i + 1
  end

  # Whether the step just submitted ends the wizard and submits the order: the service step of a Design Services
  # task, or step 4 (submission) of any other.
  def last_step?
    @job_task.design_services? || next_step >= 5
  end

  # What the options step lists, with the lookups it needs per option made once for all of them: the task's own rows
  # (with their uploaded file) and, for job-wide options, the other task of the order that already selected them.
  def load_options_step
    @options = JobOption
      .joins(:job_types)
      .where(job_types: { id: @job_task.job_type_id })
      .where("job_options.is_deleted = FALSE OR job_options.id IN (?)",
            @job_task.job_task_options.pluck(:job_option_id))
      .order(:id)
    @task_options_by_option = @job_task.job_task_options.includes(option_file_attachment: :blob).index_by(&:job_option_id)
    @other_task_by_option = @job_task.other_task_ids_using(@options.select(&:is_job_wide).map(&:id))
  end

  # Runs the block through JobOrder#apply_owner_change!. Returns :applied or :sent_back (with the "sent back for a
  # new quote" notice) when the change committed; otherwise nothing was committed: redirects with the reason and
  # returns false. The refusal has already been reported and logged by the model.
  def apply_change(&)
    result = @job_order.apply_owner_change!(actor: current_user, &)
    return refused_change(result) unless result.ok?
    return :applied unless result.value

    flash[:notice] = t("job_orders.alerts.order_sent_back_for_requote")
    :sent_back
  end

  def refused_change(result)
    case result.reason
    when :change_invalid then invalid_change(result.error.message)
    when :wrong_state then refuse_change(t("job_orders.alerts.paid_order_cannot_change"))
    when :draft_not_voidable then refuse_change(t("job_orders.alerts.owner_change_draft_order_failed", reference: error_reference))
    when :invalid_status_row then refuse_change(t("job_orders.alerts.send_back_failed", reference: error_reference))
    when :order_missing then refuse_change(t("job_orders.alerts.owner_change_order_missing"), to: job_orders_path)
    else refuse_change(t("job_orders.alerts.owner_change_busy")) # busy, deadlock: nothing was changed, retry
    end
  end

  # The change's own writes did not validate: the task errors, back to the step (update) or the order page. A new
  # task has only a title, so create never gets here.
  def invalid_change(message)
    return refuse_change(message) unless action_name == "update"

    flash[:alert] = message
    redirect_back(fallback_location: edit_job_order_job_task_path(@job_order, @job_task, step: params[:step]))
    false
  end

  def refuse_change(message, to: job_order_path(@job_order))
    respond_to do |format|
      format.html do
        flash[:alert] = message
        redirect_to to
      end
      format.any { head :conflict }
    end
    false
  end

  def create_next_task!
    highest_numbered_task = @job_order.job_tasks.maximum("CAST(SUBSTRING(title FROM '^Task #([0-9]+)$') AS INTEGER)") || 0
    next_task_number = highest_numbered_task + 1
    @job_order.job_tasks.create!(title: "Task ##{next_task_number}")
  end

  # The wizard step's writes, with the stored names of the files it attached. Raises ActiveRecord::RecordInvalid
  # (rolling the whole step back) when the task, an option or a custom service does not validate.
  def apply_task_update!
    use_custom_service! if params[:job_task] && params[:job_task][:job_service_id] == "custom"

    submitted_options = submitted_task_options
    save_task_options!(submitted_options)
    # Remove options that weren't submitted (if on that step of form)
    remove_unsubmitted_options!(submitted_options.keys) if params[:step].to_i == 3

    @job_task.update!(job_task_params.except(:job_task_options_attributes)) if job_task_params.present?
    @job_task.prefix_file_names
    @job_task = create_next_task! if params[:add_another] == "true"
  end

  # The submitted task options by job option id, leaving out those flagged _destroy.
  def submitted_task_options
    attributes = job_task_params[:job_task_options_attributes]
    return {} if attributes.blank?

    Array(attributes).each_with_object({}) do |opt, hash|
      next if opt[:_destroy] == "1"
      hash[opt[:job_option_id].to_i] = opt
    end
  end

  # Update or create options
  def save_task_options!(submitted_options)
    submitted_options.each do |job_option_id, attrs|
      @job_task.job_task_options
              .find_or_initialize_by(job_option_id: job_option_id)
              .update!(attrs.except(:_destroy, :id))
    end
  end

  # Removes the task's options outside job_option_ids, and their quoted options when the task has a quote.
  def remove_unsubmitted_options!(job_option_ids)
    @job_task.job_task_options.where.not(job_option_id: job_option_ids).destroy_all
    quote = @job_task.job_task_quote
    quote.job_task_quote_options.where.not(job_option_id: job_option_ids).destroy_all if quote
  end

  # Handle custom service if selected
  def use_custom_service!
    service_group_id = nil
    custom_service_name = nil

    params.each do |key, value|
      next unless key.start_with?('job_service_name_') && value.present?
      service_group_id = key.split('_').last.to_i
      custom_service_name = value
      break
    end

    unless service_group_id && custom_service_name.present?
      # A custom choice without a name keeps the task's current service.
      params[:job_task][:job_service_id] = @job_task.job_service_id.to_s
      return
    end

    custom_service = save_custom_service!(service_group_id, custom_service_name)
    params[:job_task][:job_service_id] = custom_service.id.to_s
    @job_task.new_custom_service = custom_service
  end

  # The task's own custom service in the group is renamed in place unless another task uses it; otherwise the task
  # gets a new custom service, recorded against this order. A group outside the task's job type is refused (raises
  # ActiveRecord::RecordInvalid, rolling the step back).
  def save_custom_service!(service_group_id, name)
    unless @job_task.custom_service_group?(service_group_id)
      @job_task.errors.add(:job_service, :not_available_for_task)
      raise ActiveRecord::RecordInvalid, @job_task
    end

    custom_service = @job_task.renamable_custom_service_in(service_group_id) ||
                     JobService.new(user_created: true, job_service_group_id: service_group_id, job_order_id: @job_order.id)
    custom_service.name = name
    custom_service.save! # JobService#update (CopiesOnEdit) keeps a deleted copy; a custom name is saved in place
    custom_service
  end

  def job_task_params
    params.require(:job_task).permit(
      :job_type_id,
      :comments,
      :job_service_id,
      job_task_options_attributes: [:id, :job_option_id, :option_file, :_destroy],
      user_files: [],
      staff_files: []
    )
  rescue ActionController::ParameterMissing
    {}
  end

  # Draft -> Waiting for Staff Approval through the locked transition (JobOrder#transition!): the status is decided
  # under the order's row lock, so a double submit writes one status row and, the mail going out only after the
  # commit and only when this request made the transition, sends one mail. A refusal changes and sends nothing. An
  # early return on one status read (below) spares non-Draft orders the task scan and the lock; the lock decides.
  def submit_for_approval
    # One status read, an optimisation only: a non-Draft order skips the task scan and the lock. The row lock in
    # transition! still decides; a stale "Draft" read just reaches it and gets a quiet :wrong_state.
    return unless @job_order.latest_status&.job_status_id == JobStatus.draft.id

    @tasks_missing_information = @job_order.tasks_missing_information
    return if @tasks_missing_information.any?

    submitted = @job_order.transition!(from: JobStatus.draft, to: JobStatus.staff_approval, actor: current_user)
    # :wrong_state is the order no longer being a Draft (another request already submitted it): a no-op, nothing to
    # say or send; the task update itself succeeded. Any other refusal is said, with the messages of
    # JobOrdersController#update_status.
    unless submitted.ok?
      flash[:alert] = t(submitted.message_key, reference: error_reference) unless submitted.reason == :wrong_state
      return
    end

    JobOrderMailer.send_job_submitted(@job_order.id).deliver_now
    flash[:notice] = t("job_orders.alerts.job_order_submitted_for_approval")
  end

  def set_job_order
    @job_order = JobOrder.not_deleted.find(params[:job_order_id])
  end

  def set_job_order_and_task
    set_job_order
    @job_task = @job_order.job_tasks.find(params[:id])
  end

  # Creating, changing and deleting tasks is for the order's owner or an admin
  # (the same rule the order page uses to show the task buttons).
  def authorize_order_owner!
    return if @job_order.tasks_managed_by?(current_user)

    flash[:alert] = t("job_orders.alerts.no_permission")
    redirect_to new_job_orders_path
  end

  # Viewing the wizard: same audience as JobOrdersController#set_job_order,
  # owner, staff or admin.
  def authorize_order!
    return if @job_order.accessible_by?(current_user)

    flash[:alert] = t("job_orders.alerts.no_permission")
    redirect_to new_job_orders_path
  end
end