# frozen_string_literal: true

class Admin::UsersController < AdminAreaController
  before_action :load_user, only: %i[show edit update change_email]
  before_action :refuse_deleted_user, only: %i[edit update change_email]
  # delete_user re-checks the admin's own password: counted in the same budget as change_password and
  # change_email (ReauthThrottle), so re-entered passwords share one attempt limit.
  include ReauthThrottle
  before_action :limit_reauth_attempts, only: :delete_user, if: :current_password_submitted?

  layout "admin_area"

  # Whitelist for sortable columns to prevent SQL injection
  SORTABLE_COLUMNS = {
    'username' => 'users.username',
    'name' => 'users.name',
    'sign_in_time' => 'lab_sessions.sign_in_time',
    'created_at' => 'users.created_at'
  }.freeze

  SORT_DIRECTIONS = %w[asc desc].freeze

  SEARCHABLE_FILTERS = %w[Name Email Username].freeze

  def index
    unless valid_sort_params?
      redirect_to admin_users_path, alert: I18n.t("admin.users.invalid_parameters")
      return
    end

    case params[:p]
    when "signed_in_users"
      load_signed_in_users
    when "new_users", nil
      load_new_users
    else
      redirect_to admin_users_path, alert: I18n.t("admin.users.invalid_parameters")
    end
  end

  def search
    unless valid_sort_params?
      redirect_to admin_users_path, alert: I18n.t("admin.users.invalid_parameters")
      return
    end

    unless params[:q].present?
      @query = ""
      @users = User.none
      flash.now[:alert] = I18n.t("admin.users.search_query_missing")
      return
    end

    @query = params[:q]
    @pagy, @users = search_users(@query, params[:filter])
  end

  def show
    @all_sessions = @edit_admin_user.lab_sessions.order(sign_in_time: :desc)
    calculate_average_session_time
    @recent_sessions = @all_sessions.limit(10).to_a
    @session_readers = PiReader.readers_by_mac(@recent_sessions.map(&:mac_address))
    @certifications = @edit_admin_user.certifications
    @admin_changes = @edit_admin_user.admin_changes.includes(:actor).newest_first.limit(20)
  end

  def edit
    @rfids = Rfid.recent_unset
  end

  def update
    rfid_error = nil
    saved = User.transaction do
      # Read again under its lock: of two saves sent at once, only the first finds a new username to mail.
      @edit_admin_user.lock!(User::GUARD_LOCK_MODE)
      # Handle RFID assignment separately
      rfid_error = assign_rfid_if_present
      raise ActiveRecord::Rollback if rfid_error

      if @edit_admin_user.update(user_params)
        true
      else
        raise ActiveRecord::Rollback # Undo rfid change if user update fails
      end
    end

    if saved
      mail_username_change(@edit_admin_user)
      redirect_to edit_admin_user_path(@edit_admin_user), notice: t("admin_area.users.flash.updated")
    else
      # the rollback restored the card rows, not the loaded association
      @edit_admin_user.association(:rfid).reset
      @rfids = Rfid.recent_unset
      if rfid_error
        # keep the admin's other edits in the form next to the refusal
        @edit_admin_user.assign_attributes(user_params)
        flash.now[:alert] = rfid_error
      end
      render :edit, status: :unprocessable_entity
    end
  end

  def change_email
    new_email = User.normalize_value_for(:email, params[:new_email].to_s)
    confirm_new_email = User.normalize_value_for(:email, params[:confirm_new_email].to_s)

    if new_email.blank? || confirm_new_email.blank?
      redirect_to edit_admin_user_path(@edit_admin_user),
                  alert: t("admin_area.users.flash.email_blank")
    elsif new_email != confirm_new_email
      redirect_to edit_admin_user_path(@edit_admin_user),
                  alert: t("admin_area.users.flash.email_mismatch")
    elsif (shape_error = User.email_shape_error(new_email))
      redirect_to edit_admin_user_path(@edit_admin_user), alert: shape_error
    # LOWER(email) matches legacy mixed-case rows and uses index_users_on_lowercase_email
    elsif User.unscoped.where("LOWER(email) = ?", new_email).where.not(id: @edit_admin_user.id).exists?
      redirect_to edit_admin_user_path(@edit_admin_user),
                  alert: t("admin_area.users.flash.email_taken")
    else
      # The same link as the user's own change: it only works for that user, signed in, within 24 hours.
      MsrMailer.email_confirmation_email(
        new_email,
        @edit_admin_user,
        MailedLink.request(@edit_admin_user, :email_change, new_email: new_email)
      ).deliver_now

      redirect_to edit_admin_user_path(@edit_admin_user),
                  notice: t("admin_area.users.flash.email_sent")
    end
  end

  def delete_repository
    Repository.find(params[:id]).hide!(by: current_user)
    redirect_to root_path, notice: t("admin_area.users.flash.repository_deleted")
  end

  def delete_user
    unless @user.admin? && @user.authenticate_password(submitted_current_password)
      redirect_to user_path(User.find(params[:id]).username), alert: t("admin_area.users.flash.invalid_password")
      return
    end
    RateLimitCounter.reset(@user.reauth_attempts_key)

    delete_user = User.find(params[:id])
    begin
      User.delete_account!(delete_user, by: @user)
    rescue User::LastAdminError => e
      redirect_to user_path(delete_user.username), alert: e.message
      return
    rescue User::NotAdminError
      redirect_to user_path(delete_user.username), alert: t("admin_area.users.flash.only_admins_delete")
      return
    end

    redirect_to root_path, notice: t("admin_area.users.flash.flagged_deleted")
  end

  def restore_user
    restore_user = User.unscoped.find(params[:id])
    User.restore_account!(restore_user, by: current_user)
    redirect_to user_path(restore_user.username), notice: t("admin_area.users.flash.restored")
  end

  def toggle_lock_user
    user_to_toggle = User.find(params[:id])
    begin
      toggle_user_lock_status(user_to_toggle)
    rescue User::LastAdminError => e
      redirect_to user_path(user_to_toggle.username), alert: e.message
      return
    end
    redirect_to user_path(user_to_toggle.username),
                notice: t(user_to_toggle.locked ? "admin_area.users.flash.locked" : "admin_area.users.flash.unlocked")
  end

  def set_role
    # User::ASSIGNABLE_ROLES and the integer ids were validated by valid_role_update_params?; the last-admin guard,
    # transaction and audit log live in User.change_roles!. The roles and the spaces are saved together.
    role = params[:role] if valid_role_update_params?
    spaces = params[:spaces].each_pair.to_h if params[:spaces].present?
    User.change_roles_and_spaces!(params[:user_ids], role, spaces, by: @user)
    flash[:notice] = t("admin_area.users.flash.spaces_changed") if spaces

    respond_to do |format|
      format.html { redirect_back(fallback_location: root_path) }
      format.json { head :ok }
      format.all { redirect_back(fallback_location: root_path) }
    end
  rescue User::LastAdminError
    refuse_role_change(User::LAST_ADMIN_MESSAGE)
  rescue User::SpacesNotAssignedError => e
    refuse_role_change(t("admin_area.users.flash.spaces_not_changed", name: e.user.name))
  end

  def manage_roles
    @admins = User.where(role: "admin").by_name
    @staff = User.where(role: "staff").by_name
    @volunteers = User.joins(:programs)
                      .where(programs: { program_type: Program::VOLUNTEER })
                      .by_name
    @roles = User::ASSIGNABLE_ROLES
    @space_list = Space.all

    @admin_spaces = build_user_spaces_hash(@admins)
    @staff_spaces = build_user_spaces_hash(@staff)
  end

  def rename_user
    user = User.find(params[:id])
    
    unless params[:rename].present?
      redirect_to user_path(user.username), alert: t("admin_area.users.flash.no_username")
      return
    end

    # Under the row lock, which reads the row again: of two equal requests at once only the first renames and mails.
    if user.with_lock(User::GUARD_LOCK_MODE) { user.update(username: params[:rename]) }
      renamed = user.saved_change_to_username?
      flash[:notice] = renamed ? t("admin_area.users.flash.renamed") : t("admin_area.users.flash.username_unchanged")
      mail_username_change(user)
    else
      flash[:alert] = validation_message(user, "failed_saves.username")
    end
    
    redirect_to user_path(user.reload.username)
  end

  private

  # Tells the member that their username changed, after the save has committed (rename_user and the edit form);
  # nothing when the save kept the same username.
  def mail_username_change(user)
    return unless user.saved_change_to_username?

    MsrMailer.username_changed_email(user, user.username_before_last_save).deliver_later
  end

  # The password the admin re-typed to delete an account (counted by ReauthThrottle).
  def submitted_current_password
    params[:password].to_s
  end


  # ============================================
  # Parameter Validation
  # ============================================

  def valid_sort_params?
    return true if params[:sort].blank? && params[:direction].blank?
    
    safe_sort_column.present? && SORT_DIRECTIONS.include?(params[:direction])
  end

  def safe_sort_column
    # Map user-provided sort param to safe column name
    SORTABLE_COLUMNS[params[:sort]&.gsub(/^(users\.|lab_sessions\.)/, '')]
  end

  def safe_order_clause
    column = safe_sort_column
    direction = SORT_DIRECTIONS.include?(params[:direction]) ? params[:direction].to_sym : :desc

    return nil unless column

    [column, direction]
  end


  def valid_role_update_params?
    params[:role].present? && 
      params[:user_ids].is_a?(Array) && 
      User::ASSIGNABLE_ROLES.include?(params[:role])
  end

  # ============================================
  # Strong Parameters
  # ============================================

  # SECURITY FIX: Removed :role from permitted params
  # Role changes should only happen through set_role action with proper authorization
  def user_params
    params.require(:user).permit(:name, :username, :gender, :student_id, :faculty, :year_of_study, :use)
  end

  # ============================================
  # User Loading
  # ============================================

  # Deleted accounts are listed on the admin pages, so their admin page opens too.
  def load_user
    @edit_admin_user = User.including_deleted.find(params[:id])
  end

  # A deleted account is only read here: it is restored from its profile page before anything is changed.
  def refuse_deleted_user
    return unless @edit_admin_user.deleted?

    redirect_to admin_user_path(@edit_admin_user), alert: t("admin_area.users.flash.deleted_account")
  end

  def load_signed_in_users
    if params[:sort].blank? && params[:direction].blank?
      params[:sort] = "sign_in_time"
      params[:direction] = "desc"
    end

    @users_temp = LabSession.joins(:user).active
    
    if params[:location].present?
      @users_temp = @users_temp.where(
        "EXISTS (SELECT 1 FROM pi_readers WHERE pi_readers.pi_mac_address = lab_sessions.mac_address " \
        "AND LOWER(pi_readers.pi_location) = LOWER(?))", params[:location]
      )
    end

    if (order_clause = safe_order_clause)
      column, direction = order_clause
      @users_temp = @users_temp.order(column => direction, "lab_sessions.id" => direction)
    else
      @users_temp = @users_temp.order(lab_sessions: { sign_in_time: :desc, id: :desc })
    end

    @pagy, @users_temp = pagy(@users_temp, limit: 20)
    users = User.including_deleted.with_last_sign_in.where(id: @users_temp.map(&:user_id)).index_by(&:id)
    @users = @users_temp.map { |lab_session| users[lab_session.user_id] }
  end

  def load_new_users
    if params[:sort].blank? && params[:direction].blank?
      params[:sort] = "created_at"
      params[:direction] = "desc"
    end

    @pagy, @users = pagy(order_users(User.including_deleted.with_last_sign_in), limit: 20)
  end

  # Orders a user list by the whitelisted sort column. "Signed in" sorts by each user's newest
  # visit (users who never signed in count as oldest), so a user appears once however many
  # visits they have and no lab_sessions rows are loaded.
  # Ties are broken by users.id, in the sort direction, so every page of a paginated list is
  # stable and no user repeats or is skipped between pages.
  def order_users(scope)
    column, direction = safe_order_clause
    return scope.order(created_at: :desc, id: :desc) unless column
    return scope.order(Arel.sql(column) => direction, id: direction) unless column == SORTABLE_COLUMNS["sign_in_time"]

    ordering = Arel.sql(User::LAST_SIGN_IN_SQL).public_send(direction)
    scope.order(direction == :asc ? ordering.nulls_first : ordering.nulls_last, id: direction)
  end

  # ============================================
  # Search
  # ============================================

  SEARCH_COLUMNS = {
    "Name" => %w[users.name],
    "Email" => %w[users.email],
    "Username" => %w[users.username]
  }.freeze

  # The filter picks one column; without a known filter all three are searched.
  def search_users(query, filter)
    columns = SEARCH_COLUMNS.fetch(filter) { SEARCH_COLUMNS.values.flatten }
    scope = User.including_deleted.with_last_sign_in.matching_text(query, *columns)

    pagy(order_users(scope), limit: 20)
  end

  # ============================================
  # Session Calculations
  # ============================================

  def calculate_average_session_time
    total_minutes = 0
    session_count = 0

    @all_sessions.each do |session|
      next if session.blank?

      end_time = session.ended? ? session.sign_out_time : Time.zone.now
      total_minutes += (end_time - session.sign_in_time) / 60
      session_count += 1
    end

    @average_time = session_count > 0 ? (total_minutes / session_count).round : 0
  end

  # ============================================
  # RFID Assignment
  # ============================================

  # Moves the chosen card to the user through the shared rules (Rfid.unlink_from_user!
  # for the card they hold now, which stays as an unlinked row, then Rfid.link_to_user!).
  # Returns nil, or the refusal message; the caller rolls the whole update back on one.
  def assign_rfid_if_present
    return unless params[:user][:rfid].present?

    rfid = Rfid.find_by(id: params[:user][:rfid])
    return unless rfid

    # Do nothing if the RFID is already the user's
    return if @edit_admin_user.rfid&.id == rfid.id

    Rfid.unlink_from_user!(@edit_admin_user, actor: current_user)
    error = Rfid.link_to_user!(rfid.card_number, @edit_admin_user)
    error && "RFID card #{error}"
  end


  # ============================================
  # User Management
  # ============================================

  # Locking is guarded (it removes a usable admin); unlocking never is. Which of the
  # two to do is decided from the row re-read under the guard's locks (lock! reloads
  # `user`), never from the state read before them: a lock or unlock by another admin
  # in between must not be overwritten with a stale decision.
  def toggle_user_lock_status(user)
    User.guarding_last_admin!([user.id], message: User::LAST_ADMIN_LOCK_MESSAGE,
                                         only_if: -> { lock_wanted?(user.lock!(User::GUARD_LOCK_MODE)) }) do
      lock_wanted?(user) ? user.admin_lock!(by: current_user) : user.admin_unlock!(by: current_user)
    end
  end

  # The state the button names. A page opened before this release posts none and still flips what is stored, for one
  # release; remove the flip after that.
  def lock_wanted?(user) = params.fetch(:locked) { !user.locked }.to_s == "true"

  # ============================================
  # Role Management
  # ============================================

  # Nothing was saved: the admin is told why, as a redirect or, for a script request, a 422 with the message.
  def refuse_role_change(message)
    respond_to do |format|
      format.json { render json: { error: message }, status: :unprocessable_content }
      format.any { redirect_back(fallback_location: root_path, alert: message) }
    end
  end

  # The ids of the spaces each user is assigned to, keyed by user id; one query however many users.
  def build_user_spaces_hash(users)
    space_ids = StaffSpace.where(user_id: users.map(&:id)).pluck(:user_id, :space_id).group_by(&:first)
    users.to_h { |user| [user.id, space_ids.fetch(user.id, []).map(&:last)] }
  end
end