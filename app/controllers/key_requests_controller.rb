class KeyRequestsController < SessionsController
  include KeyAreaAccess

  before_action :signed_in
  before_action :ensure_can_request_keys
  before_action :check_key_request, only: %i[new create]
  before_action :set_key_request, only: %i[show steps update_steps]
  before_action :ensure_request_owner, only: %i[steps update_steps]
  before_action :ensure_editable, only: %i[steps update_steps]
  before_action :set_form_options, only: %i[new create steps update_steps]

  def index
    if @user.key_request.nil?
      redirect_to new_key_request_path
    elsif @user.key_request.status_in_progress?
      redirect_to key_request_steps_path(
                    key_request_id: @user.key_request.id,
                    step: 1
                  )
    else
      redirect_to key_request_path(@user.key_request.id)
    end
  end

  def show
    unless @key_request.viewable_by?(@user)
      redirect_to staff_dashboard_index_path,
                  alert: "You don't have the permissions to view this"
    end

    @key_certification = @key_request.display_user.key_certification
  end

  def new
    @key_request = KeyRequest.new
  end

  def create
    @key_request =
      KeyRequest.new(
        key_request_params.merge(user_id: @user.id, status: :in_progress)
      )

    if @key_request.save
      redirect_to key_request_steps_path(
                    key_request_id: @key_request.id,
                    step: 2
                  )
    else
      flash.now[:alert] = validation_message(@key_request, "errors.key_requests.not_created")
      render :new
    end
  end

  WIZARD_VIEWS = {
    1 => "key_requests/wizard/personal_information",
    2 => "key_requests/wizard/lab_rules",
    3 => "key_requests/wizard/safety_questionnaire",
    4 => "key_requests/wizard/policies",
    5 => "key_requests/wizard/agreement"
  }.freeze
  BOOLEAN_STEP_FIELDS = %i[read_lab_rules read_policies read_agreement].freeze

  # GET: shows one step of the wizard. It never changes the request.
  def steps
    @step = wizard_step
    if WIZARD_VIEWS.key?(@step)
      render WIZARD_VIEWS[@step]
    elsif @step == 6
      redirect_to key_request_steps_path(key_request_id: @key_request.id, step: 5)
    else
      redirect_to_first_step "Invalid step number"
    end
  end

  # PATCH: saves the submitted fields, then shows the next step (or submits the
  # request after the last one).
  def update_steps
    @step = wizard_step
    return if params[:key_request].present? && !save_posted_answers

    if WIZARD_VIEWS.key?(@step)
      render WIZARD_VIEWS[@step]
    elsif @step == 6
      submit_key_request
    else
      redirect_to_first_step "Invalid step number"
    end
  end

  private

  # The first form (new request and wizard step 1) offers every space as department and every admin as supervisor.
  def set_form_options
    @space_options = Space.options
    @supervisor_options = User.admin_options
  end

  def wizard_step
    params[:step].present? ? params[:step].to_i : 1
  end

  def normalize_boolean_fields
    BOOLEAN_STEP_FIELDS.each do |field|
      next unless params[:key_request][field].present?

      params[:key_request][field] = params[:key_request][field] == "true"
    end
  end

  # Saves the posted fields. When they were not saved, answers the request and returns false.
  def save_posted_answers
    normalize_boolean_fields
    return true if @key_request.save_answers(key_request_params)

    @key_request.errors.any? ? redirect_to_unsaved_step : refuse_edit
    false
  end

  def redirect_to_unsaved_step
    redirect_to key_request_steps_path(key_request_id: @key_request.id, step: @step == 1 ? 1 : @step - 1),
                alert: validation_message(@key_request, "errors.key_requests.step_not_saved")
  end

  # A request that failed validation goes back to the form naming what is missing; one that is no
  # longer in progress goes to its own page, which the form's pages would send it on to anyway.
  def submit_key_request
    if @key_request.submit
      redirect_to @key_request,
                  notice:
                    "You have successfully submitted the key request form, please wait a few days for an admin to review your form."
    elsif @key_request.errors.any?
      redirect_to_first_step validation_message(@key_request, "errors.key_requests.not_submitted")
    else
      redirect_to @key_request, alert: t("errors.key_requests.already_submitted")
    end
  end

  # Once submitted, a request is changed only after an admin denies it (a denied request is
  # editable again).
  def ensure_editable
    refuse_edit unless @key_request.editable_by_owner?
  end

  def refuse_edit
    state = @key_request.status_approved? ? "approved" : "submitted and waiting for approval"
    redirect_to @key_request,
                alert: "This key request is already #{state}, so it cannot be edited. An admin must send it back before you can change it."
  end

  def redirect_to_first_step(alert)
    redirect_to key_request_steps_path(key_request_id: @key_request.id, step: 1),
                alert: alert
  end

  def ensure_request_owner
    return if @key_request.owned_by?(@user)

    redirect_to staff_dashboard_index_path,
                alert: "You don't have the permission to edit this key request."
  end

  def key_request_params
    params.require(:key_request).permit(
      :student_number,
      :phone_number,
      :emergency_contact,
      :emergency_contact_relation,
      :emergency_contact_phone_number,
      :space_id,
      :user_status,
      :supervisor_id,
      :read_lab_rules,
      :read_policies,
      :read_agreement,
      :question_1,
      :question_2,
      :question_3,
      :question_4,
      :question_5,
      :question_6,
      :question_7,
      :question_8,
      :question_9,
      :question_10,
      :question_11,
      :question_12,
      :question_13,
      :question_14
    )
  end

  def check_key_request
    unless @user.key_request.nil?
      redirect_to staff_dashboard_index_path,
                  notice:
                    "You already have a key request. You can edit your current key request."
    end
  end

  def set_key_request
    id = params[:id].present? ? params[:id] : params[:key_request_id]
    @key_request = KeyRequest.find_by(id: id)

    if @key_request.nil?
      redirect_to staff_dashboard_index_path, alert: "Key was not found."
    end
  end
end
