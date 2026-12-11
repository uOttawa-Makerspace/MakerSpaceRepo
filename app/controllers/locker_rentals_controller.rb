class LockerRentalsController < SessionsController
  before_action :current_user
  before_action :signed_in
  # Also sets @locker_rental
  before_action :check_permission, except: %i[index new create]
  before_action :refuse_renter_edits_beyond_state, only: :update
  before_action :refuse_unoffered_request_type, only: :create
  layout 'staff_area', only: [:admin]
  layout 'admin_area', only: [:assign_locker]

  RENTAL_TABLE_ASSOCIATIONS = %i[locker rented_by locker_payments].freeze

  def index
    @own_locker_rentals = current_user.locker_rentals
  end

  def expired
    @expired_locker_rentals =
      LockerRental.active.where(owned_until: ..DateTime.current)
  end

  def admin
    base_rentals = LockerRental.order(created_at: :desc).not_cancelled
    
    # Requirement: Split between requests that have been dealt with vs requests that have not been looked at
    @pending_requests = base_rentals.reviewing
    @active_rentals = base_rentals.where(state: %i[await_payment active])
    # Paid, but the payment could not be applied: staff must decide. Includes cancelled rentals (their payment
    # is still unresolved). The same scope drives the badge in the tables below.
    @held_rentals = LockerRental.with_held_payment.includes(*RENTAL_TABLE_ASSOCIATIONS).order(created_at: :desc)

    respond_to do |format|
      # The JSON carries the rental columns only, so it loads no associations.
      format.json { render json: { pending: @pending_requests, active: @active_rentals } }
      format.all do
        # Only the tables read the locker, tenant and payments; the JSON above serializes columns only.
        @pending_requests, @active_rentals = [@pending_requests, @active_rentals].map { |rentals| rentals.includes(*RENTAL_TABLE_ASSOCIATIONS) }
        render layout: 'staff_area'
      end
    end
  end

  def assign_locker
    @locker_rental = LockerRental.new
  end

  def show
    # Staff can assign any locker, so they get nil (no audience filter). 
    # Regular users are filtered so they only see their allowed lockers.
    audience = if current_user.staff? then nil
               elsif current_user.student? then 'gng'
               else 'general'
               end

    # Only show available lockers matching the user's audience
    @locker_select_options =
      Locker.available(audience).includes(:locker_size).order_by_specifier.map do |locker|
        [
          locker.specifier,
          locker.id,
          { data: { size: locker.locker_size.size, staff_only: !locker.available } }
        ]
      end

    if @locker_rental&.locker
      @locker_select_options.prepend [
        @locker_rental.locker.specifier,
        @locker_rental.locker.id,
        { data: { size: @locker_rental.locker.locker_size.size } }
      ]
    end
  end

  def new
    @locker_rental = LockerRental.new
    # Only locker types enabled by admin
    new_instance_attributes
  end

  def create
    # Allow staff to assign lockers
    return lockers_not_accepted_response unless current_user.staff? || LockerOption.lockers_enabled
    # Staff named a renter who does not exist: refuse, never fall back to themself
    # (the fallback below is only for a request that names no renter at all).
    return create_renter_not_found_response if unknown_renter_username?

    # Force all new lockers to be assigned to the user submitting the request
    @locker_rental =
      LockerRental.new(
        locker_rental_params.with_defaults(rented_by_id: current_user.id)
      )
    # If locker rental needs a decision
    record_create_decision unless @locker_rental.reviewing?

    if @locker_rental.save
      rental_created_response
    else
      new_instance_attributes
      render :new, status: :unprocessable_content
    end
  end

  def update
    @locker_rental = LockerRental.find(params[:id])
    return renter_not_found_response if unknown_renter_username?

    case update_under_lock
    when :stale then stale_page_response
    when :state_refused then state_refused_response
    when :saved then rental_updated_response
    else update_failed_response
    end
  end

  def renew
    @locker_rental = LockerRental.find(params[:id])
    unless current_user.staff? || current_user == @locker_rental.rented_by
      redirect_to locker_rentals_path
      return
    end

    case renew_under_lock
    when :not_renewable
      redirect_to @locker_rental, alert: t('errors.lockers.not_renewable')
    when :saved
      @locker_rental.notify_after_commit
      # Committed; only now the Shopify call: last term's draft is settled so it cannot be paid a second time
      @locker_rental.sync_shopify_draft_order_after_commit
      redirect_to @locker_rental,
                  notice: t('lockers.flash.renewal_started')
    else
      flash[:alert] = validation_message(@locker_rental, 'errors.lockers.renewal_failed')
      render :show, status: :unprocessable_content
    end
  end

  # Requirement: Have a column like 'contacted' with a checkbox so I can keep track if I email people
  def toggle_contacted
    # Security check: only staff can modify clearance contacted status
    unless current_user.staff?
      head :forbidden
      return
    end

    @locker_rental.update_column(:contacted_for_clearance, !@locker_rental.contacted_for_clearance)
    head :no_content
  end

  private

  # Requirement: Ideally I would like to have an 'indefinite' option for the date
  # We check this if the state is changing to active OR if it's already active (Move Locker)
  def assign_requested_owned_until
    date = @locker_rental.owned_until
    date = locker_rental_params[:owned_until] if locker_rental_params.key?(:owned_until)
    if @locker_rental.indefinite == '1'
      date = nil
    elsif date.blank? && defaults_to_semester_end?
      date = Semester.current.end_of_term
    end
    @locker_rental.assign_owned_until(date)
  end

  def defaults_to_semester_end?
    @locker_rental.state_changed?(to: :active) || (current_user.staff? && @locker_rental.active?)
  end

  def check_permission
    # If user accesses a locker rental by ID
    if params[:id].present?
      @locker_rental = LockerRental.find(params[:id])
      # Allow if getting own locker rental
      return if @locker_rental.rented_by == current_user
    end
    # Always allow staff
    return if current_user.staff?

    redirect_to locker_rentals_path, alert: t('lockers.access_denied')
  end

  # A renter may only change the state of their own rental (to cancel it). Any other field in the request is
  # refused with a message instead of being dropped without a word.
  def refuse_renter_edits_beyond_state
    return if current_user.staff?
    return if (renter_params_keys - %w[state]).empty?

    message = t('lockers.renter_edit_refused')
    respond_to do |format|
      format.html { redirect_to @locker_rental, alert: message }
      format.json { render json: { error: message }, status: :unprocessable_entity }
    end
  end

  def renter_params_keys
    fields = params[:locker_rental]
    fields.respond_to?(:keys) ? fields.keys : []
  end

  # The request types the form offers this user, as [label, value] pairs.
  def available_request_types
    {
      staff: (t('lockers.request_type_labels.staff') if current_user.staff?),
      student: (t('lockers.request_type_labels.student') if current_user.student?),
      general: t('lockers.request_type_labels.general')
    }.compact.invert
  end

  # A new request must name one of the types the form offers this user (a student cannot file as staff).
  def refuse_unoffered_request_type
    return unless current_user.staff? || LockerOption.lockers_enabled
    return if available_request_types.value?(locker_rental_params[:requested_as].to_s.to_sym)

    @locker_rental = LockerRental.new
    @locker_rental.errors.add(:requested_as, t('errors.lockers.request_type_not_offered'))
    new_instance_attributes
    render :new, status: :unprocessable_content
  end

  def lockers_not_accepted_response
    flash[:alert] = t('errors.lockers.not_accepted')
    redirect_to locker_rentals_path
  end

  def create_renter_not_found_response
    @locker_rental = LockerRental.new
    @locker_rental.errors.add(:base, renter_not_found_message)
    new_instance_attributes
    render :new, status: :unprocessable_content
  end

  # A rental created in any state but reviewing is decided by the creating user. Explicitly handle indefinite
  # state so it overrides any submitted dates; otherwise a missing end date is the end of this semester.
  def record_create_decision
    @locker_rental.decided_by = current_user
    if @locker_rental.indefinite == '1'
      @locker_rental.owned_until = nil
    else
      @locker_rental.owned_until ||= Semester.current.end_of_term
    end
  end

  def rental_created_response
    @locker_rental.notify_after_commit
    redirect_back fallback_location: :new_locker_rental,
                  notice: (t('lockers.flash.assigned') if @locker_rental.active?)
  end

  def new_instance_attributes
    @available_fors = available_request_types
    # Don't allow new request if user already has an active or pending request
    @pending_locker_request = current_user.locker_rentals.pending.first
    @locker_product_info = LockerOption.locker_product_info || { variants: {} }
  end

  # Locked and reloaded, then the renewal voids last term's open checkout in the same transaction. A rental with a held
  # payment is not renewed (the save is refused with a message).
  # Returns :saved, :invalid or :not_renewable.
  def renew_under_lock
    LockerRental.transaction do
      @locker_rental.lock!
      next :not_renewable unless @locker_rental.renewable?
      next :invalid unless @locker_rental.extend_until(Semester.current.end_of_term, state: :await_payment, decided_by: current_user)

      @locker_rental.void_unpayable_checkouts
      :saved
    end
  end

  # Everything here runs on the row locked FOR UPDATE and reloaded: the guards, the save and the settlement of
  # held payments all see the CURRENT state (a webhook payment may have activated or the other staff member
  # cancelled it since this page was rendered), and a concurrent webhook waits for the commit. A held payment settled by
  # an assignment pays the checkout it was paid through first; then a save that leaves awaiting payment or starts a new
  # term voids the open checkout, in the same transaction. Returns the outcome: :stale, :state_refused, :saved or
  # :invalid.
  def update_under_lock
    LockerRental.transaction do
      @locker_rental.lock!
      next :stale if stale_page?

      # Assign new parameters but don't commit yet
      @locker_rental.assign_attributes(locker_rental_params.except(:owned_until))
      @locker_rental.decided_by = current_user
      assign_requested_owned_until
      next :state_refused if renter_state_change_refused?
      next :invalid unless @locker_rental.save

      settle_held_payments_on_activation
      @locker_rental.void_unpayable_checkouts
      :saved
    end
  end

  # Assigning the rental active also settles one held payment, in the same transaction as the save.
  def settle_held_payments_on_activation
    return unless current_user.staff? && @locker_rental.saved_change_to_state? && @locker_rental.active?

    @locker_rental.settle_held_payments!(by: current_user)
  end

  def renter_not_found_response
    respond_to do |format|
      format.html do
        flash[:alert] = "#{t('errors.lockers.update_failed')}#{helpers.tag.br}#{renter_not_found_message}".html_safe
        redirect_back fallback_location: :locker_rentals
      end
      format.json { render json: { base: [renter_not_found_message], error: renter_not_found_message }, status: :unprocessable_entity }
    end
  end

  def state_refused_response
    message = state_refused_message
    flash[:alert] = message
    respond_to do |format|
      format.html { render :show, status: :unprocessable_content }
      format.json { render json: { error: message }, status: :unprocessable_entity }
    end
  end

  # Committed: the mail, then the Shopify call (no transaction, no row lock held).
  def rental_updated_response
    @locker_rental.notify_after_commit
    draft_synced = @locker_rental.sync_shopify_draft_order_after_commit
    warning = draft_synced ? nil : draft_not_removed_message
    respond_to do |format|
      format.html do
        if warning
          flash[:alert] = warning
        else
          flash[:notice] = rental_updated_notice
        end
        redirect_back fallback_location: :locker_rentals
      end
      # 204 normally; 200 with { warning: ... } when the rental was updated but its Shopify checkout could not
      # be removed, so a JSON client can tell the difference.
      format.json { warning ? render(json: { warning: warning }, status: :ok) : head(:no_content) }
    end
  end

  def update_failed_response
    respond_to do |format|
      format.html do
        flash[:alert] = t('errors.lockers.update_failed') + helpers.tag.br +
          @locker_rental.errors.full_messages.join(helpers.tag.br)
        redirect_back fallback_location: :locker_rentals
      end
      # the field errors as before, plus the sentence to show
      format.json do
        render json: @locker_rental.errors.to_hash.merge(error: validation_message(@locker_rental, 'errors.lockers.update_failed')),
               status: :unprocessable_entity
      end
    end
  end

  def renter_not_found_message
    t('errors.lockers.renter_not_found')
  end

  def state_refused_message
    t(@locker_rental.state_was == 'active' && @locker_rental.cancelled? ? 'errors.lockers.cancel_active' : 'errors.lockers.cancel_pending_only')
  end

  # The update notice; when the old pay link could not be removed yet, it says that is done in the background.
  def rental_updated_notice
    key = @locker_rental.old_draft_queued? ? 'lockers.flash.rental_updated_old_link_pending' : 'lockers.flash.rental_updated'
    t(key)
  end

  # The cancellation is committed but Shopify did not confirm the draft order delete (reported to staff).
  def draft_not_removed_message
    t(current_user.staff? ? 'errors.lockers.draft_not_removed_staff' : 'errors.lockers.draft_not_removed_renter')
  end

  # The one rule for non-staff: the only state changes a renter may make on their own rental. Everything
  # else (activating, sending to payment, reviewing, ending a paid rental) is staff's.
  RENTER_STATE_CHANGES = [%w[reviewing cancelled], %w[await_payment cancelled]].freeze

  def renter_state_change_refused?
    !current_user.staff? && @locker_rental.state_changed? &&
      RENTER_STATE_CHANGES.exclude?([@locker_rental.state_was, @locker_rental.state])
  end

  # The staff forms send the state the page was rendered with. If the locked row has moved on (a payment
  # activated it, someone else cancelled it) the action is refused instead of applied on a stale view, so e.g.
  # a cancel of "unpaid" can never land on a rental that has just been paid.
  def stale_page?
    params[:expected_state].present? && params[:expected_state] != @locker_rental.state
  end

  def stale_page_response
    message = t('errors.lockers.stale', state: @locker_rental.state)
    respond_to do |format|
      format.html do
        flash[:alert] = message
        redirect_to @locker_rental
      end
      format.json { render json: { error: message }, status: :conflict }
    end
  end

  # A staff request that names a renter by username that matches no user, and names no renter by id. When an
  # id is sent it wins and the username is only the display text of the search box. A deleted or deactivated
  # user found by id (or by username) fails the rental's eligibility validation instead.
  def unknown_renter_username?
    username = submitted_rental_field(:rented_by_username)
    current_user.staff? && username.present? && submitted_rental_field(:rented_by_id).blank? &&
      !User.unscoped.exists?(username: username.to_s)
  end

  # The submitted locker_rental fields. Anything other than a hash of fields (a plain string, say) is
  # answered like a missing parameter.
  def locker_rental_fields
    fields = params.require(:locker_rental)
    raise ActionController::ParameterMissing, :locker_rental unless fields.is_a?(ActionController::Parameters)

    fields
  end

  # One submitted field, or nil when there are no fields to read it from.
  def submitted_rental_field(name)
    fields = params[:locker_rental]
    fields[name] if fields.is_a?(ActionController::Parameters)
  end

  def locker_rental_params
    common_permitted = %i[
      preferred_locker_id
      notes
      requested_as
      repository_id
      course_name_id
      section_name
      team_name
      contacted_for_clearance
      indefinite # Permit the indefinite virtual attribute
    ]

    staff_additional_permitted = %i[
      locker_id
      rented_by_id
      repository_id
      requested_as
      state
      owned_until
      notes
      staff_notes
      contacted_for_clearance
    ]

    if current_user.staff?
      admin_params =
        locker_rental_fields.permit(*common_permitted, *staff_additional_permitted)

      # FIXME replace that search with a different one, return ID instead
      # If username is given (since search can do that)
      rented_by_user =
        User.unscoped.find_by(username: submitted_rental_field(:rented_by_username))
      if rented_by_user
        # then convert to user id
        admin_params.reverse_merge!(rented_by_id: rented_by_user.id)
      end

      admin_params
    elsif params[:id]
      # If updating, only allow cancellations
      locker_rental_fields.permit(:state)
    else
      locker_rental_fields.permit(*common_permitted)
    end
  end
end
