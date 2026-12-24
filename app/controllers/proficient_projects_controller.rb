# frozen_string_literal: true

class ProficientProjectsController < DevelopmentProgramsController
  include AdminOnly
  include StaffOnly
  before_action :ensure_admin,
                only: %i[
                  new
                  create
                  edit
                  update
                  destroy
                ]
  before_action :ensure_staff,
                only: %i[
                  requests
                  approve_project
                  revoke_project
  ]
  before_action :set_proficient_project,
                only: %i[show destroy edit update complete_project]
  before_action :grant_access_to_project, only: [:show]
  before_action :set_training_categories,
                :set_drop_off_location,
                only: %i[new edit]
  before_action :set_files_photos_videos, only: %i[show edit]
  before_action :with_development_header

  def index
    @skills = Skill.includes(trainings: { proficient_projects: { photos: { image_attachment: :blob } } }).order(:id)
    @requirements_by_project = TrainingRequirement.all.group_by(&:proficient_project_id)
    @order_item = current_order.order_items.new
    @order_items_by_project = current_user.order_items.completed_order.group_by(&:proficient_project_id)
    @in_progress_project_ids = current_user.order_items.in_progress.pluck(:proficient_project_id).to_set
    @bought_project_ids =
      current_user.order_items.where(status: ["Awarded", "In progress", "Waiting for approval"]).pluck(:proficient_project_id).to_set
    @held_training_levels = current_user.held_training_levels
  end

  def requests
    @order_item_waiting_for_approval =
      OrderItem
        .standing
        .waiting_for_approval
        .includes(:proficient_project, order: :display_user, files_attachments: :blob)
        .order(updated_at: :asc)
  end

  def new
    @proficient_project = ProficientProject.new
    @training_levels ||= TrainingLevel::WITH_GENERAL
    @trainings = Training.all
  end

  def show
    @project_requirements = @proficient_project.project_requirements
    @inverse_required_projects = @proficient_project.inverse_required_projects
    @proficient_projects_selected =
      ProficientProject
        .where.not(
          id:
            @project_requirements.pluck(
              :required_project_id
            ) << @proficient_project.id
        )
        .order(title: :asc)
    @valid_urls = @proficient_project.extract_valid_urls
    @order_item =
      current_user
        .order_items
        .where(proficient_project: @proficient_project)
        .order(updated_at: :desc)
        .first
  end

  def create
    @proficient_project = ProficientProject.new(proficient_project_params)
    case save_new_project
    when :created
      redirect_to proficient_project_path(@proficient_project.id),
                  notice: t("proficient_projects.flash.created")
    when :refused
      redirect_to request.path, alert: @photo_refusal
    else
      @training_levels ||= TrainingLevel::WITH_GENERAL
      @training_categories = Training.all.order(:name_en).pluck(:name_en, :id)
      @drop_off_location = DropOffLocation.all.order(name: :asc)
      @trainings = Training.all
      flash.now[:alert] = validation_message(@proficient_project, "errors.shop.projects.create_invalid")
      render "new", status: :unprocessable_content
    end
  end

  def destroy
    if @proficient_project.destroy
      respond_to do |format|
        format.html do
          redirect_to proficient_projects_path,
                      notice: t("proficient_projects.flash.deleted")
        end
        format.json { head :no_content }
      end
    else
      refuse_destroy
    end
  end

  def edit
    @training_levels = TrainingLevel::WITH_GENERAL
    @trainings = Training.all
    @training_requirements = TrainingRequirement.all.where(proficient_project_id: @proficient_project.id)
  end

  def update
    case save_project_changes
    when :updated
      flash[:notice] = t("proficient_projects.flash.updated")
      redirect_to proficient_project_path(@proficient_project.id)
    when :refused
      redirect_to edit_proficient_project_path(@proficient_project), alert: @photo_refusal
    else
      flash.now[:alert] = validation_message(@proficient_project, "errors.shop.projects.update_invalid")
      @training_categories = Training.all.order(:name_en).pluck(:name_en, :id)
      @training_levels = TrainingLevel::WITH_GENERAL
      @trainings = Training.all
      @drop_off_location = DropOffLocation.all.order(name: :asc)
      set_files_photos_videos
      render "edit", status: :unprocessable_content
    end
  end

  def proficient_project_modal
    @proficient_project = ProficientProject.find(params[:proficient_project_id])
    render layout: false
  end

  def complete_project
    order_items =
      current_user.order_items.completed_order.where(
        proficient_project_id: @proficient_project
      )
    if !order_items.present?
      flash[:alert] = t("errors.shop.projects.not_found")
    elsif (submission = order_items.in_progress.first)
      submit(submission)
    else
      flash[:alert] = t("errors.shop.projects.not_in_progress")
    end
    redirect_to @proficient_project
  end

  def approve_project
    order_item = OrderItem.find_by(id: params[:oi_id])
    if order_item.nil?
      flash[:alert] = I18n.t("errors.shop.projects.submission_not_found")
    else
      award(order_item)
    end
    redirect_to(order_item.nil? || current_user.admin? ? requests_proficient_projects_path : order_item.proficient_project)
  end

  def revoke_project
    order_item = OrderItem.find_by(id: params[:oi_id])
    if order_item.nil?
      flash[:alert] = I18n.t("errors.shop.projects.submission_not_found")
    else
      revoke(order_item)
    end
    redirect_to requests_proficient_projects_path
  end

  def generate_acquired_badge
    badge =
      Training.where(
        id: params[:training_id],
      ).first
    if badge.present?
      render plain: "#{badge.name_en} - #{params[:level]}"
    else
      render plain: "No badges will be acquired"
    end
  end

  private

  # A project that could not be deleted stays, and says why.
  def refuse_destroy
    respond_to do |format|
      format.html do
        redirect_to proficient_project_path(@proficient_project),
                    alert: validation_message(@proficient_project, "errors.shop.projects.not_deleted")
      end
      format.json { render json: { errors: @proficient_project.errors.full_messages }, status: :unprocessable_content }
    end
  end

  def grant_access_to_project
    if current_user
         .order_items
         .completed_order
         .where(
           proficient_project: @proficient_project,
           status: ["Awarded", "In progress", "Waiting for approval"]
         )
         .blank? && !current_user.staff?
        redirect_to development_programs_path
        # an alert on its way to the project page says why, so it is carried on instead
        flash[:alert] ||= t("errors.shop.projects.no_access")
        flash.keep(:alert)
      end
  end

  def proficient_project_params
    params.require(:proficient_project).permit(
      :title,
      :title_fr,
      :description,
      :description_fr,
      :training_id,
      :level,
      :cc,
      :has_project_kit,
      :drop_off_location_id,
      :is_virtual
    )
  end

  # What the submit form posts: the member's comment and the files.
  def submission_params
    params.require(:order_item).permit(:user_comments, files: [])
  end

  # What the approve and revoke forms post: the staff comment only. The submitted files stay as the member sent them.
  def review_params
    params.require(:order_item).permit(:admin_comments)
  end

  # Sends the member's item for approval, then mails the admins and the member.
  def submit(submission)
    if submission.submit_for_approval(submission_params)
      MsrMailer.send_admin_pp_evaluation(@proficient_project).deliver_later
      MsrMailer.send_user_pp_evaluation(@proficient_project, current_user).deliver_later
      flash[
        :notice
      ] = "Congratulations on submitting this proficient project! The proficient project will now be reviewed by an admin in around 5 business days."
    else
      flash[:alert] = submission_refusal(submission)
    end
  end

  # Why a submission was not taken: its order was cancelled, it did not save, or it is no longer in progress.
  def submission_refusal(submission)
    return t("errors.shop.projects.order_cancelled") if submission.errors.added?(:order, :cancelled)
    return validation_message(submission, "errors.shop.projects.submit_invalid") if submission.errors.any?

    t("errors.shop.projects.not_in_progress")
  end

  # Awards the badge for a submission waiting for approval, then mails the result. A submission in
  # any other state, or one that fails validation, awards nothing and says which.
  def award(order_item)
    case (result = award_result(order_item))
    when :awarded
      member = order_item.order.user # nil for a deleted account, which is mailed nothing
      MsrMailer.send_results_pp(order_item, member, "Passed").deliver_now if member
      flash[:notice] = t("proficient_projects.flash.approved")
    when :not_waiting
      flash[:alert] = I18n.t("errors.shop.projects.not_waiting")
    when :cancelled
      flash[:alert] = I18n.t("errors.shop.projects.order_cancelled")
    else
      flash[:alert] = validation_message(result.record, "errors.shop.projects.approve_invalid")
    end
  end

  # :awarded, :not_waiting, or the RecordInvalid / RecordNotSaved that rolled the award back.
  def award_result(order_item)
    return :awarded if order_item.award!(@user, review_params)

    order_item.errors.added?(:order, :cancelled) ? :cancelled : :not_waiting
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved => e
    e
  end

  # Revokes a submission waiting for approval, then mails the result. A submission in any other state, one
  # of a cancelled order, or one that fails validation, revokes nothing and says which.
  def revoke(order_item)
    case (result = revoke_result(order_item))
    when :revoked
      member = order_item.order.user # nil for a deleted account, which is mailed nothing
      MsrMailer.send_results_pp(order_item, member, "Failed").deliver_now if member
      flash[:alert_yellow] = t("proficient_projects.flash.revoked")
    when :not_waiting
      flash[:alert] = I18n.t("errors.shop.projects.not_waiting")
    when :cancelled
      flash[:alert] = I18n.t("errors.shop.projects.order_cancelled")
    else
      flash[:alert] = validation_message(result.record, "errors.shop.projects.revoke_invalid")
    end
  end

  # :revoked, :not_waiting, :cancelled, or the RecordInvalid / RecordNotSaved that rolled the revoke back.
  def revoke_result(order_item)
    return :revoked if order_item.reject!(review_params)

    order_item.errors.added?(:order, :cancelled) ? :cancelled : :not_waiting
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved => e
    e
  end

  # Saves the new project with its requirements, photos and files in one transaction: :created,
  # :invalid (the project failed validation) or :refused (a photo was refused, so nothing is
  # stored; the reason is in @photo_refusal). A file of a type that is not accepted is left out
  # with an alert; a posted file id that cannot be attached (PostedBlobLookup) rolls all of it back.
  def save_new_project
    ProficientProject.transaction do
      if @proficient_project.save
        create_training_requirements
        create_photos
        create_files
        :created
      else
        :invalid
      end
    end
  rescue Photo::Refused => e
    @photo_refusal = "#{I18n.t('errors.shop.projects.photos_refused_on_create')} #{e.message}"
    :refused
  rescue ActiveRecord::RecordInvalid => e
    refuse_training_requirement(e.record)
  end

  def create_training_requirements
    pairs = @proficient_project.training_requirement_pairs(params[:training_requirements_id], params[:training_requirements_level])
    pairs.each { |training_id, level| @proficient_project.create_training_requirements(training_id, level) }
  end

  def create_photos
    Photo.create_from_uploads!(Array(params["images"]), proficient_project_id: @proficient_project.id)
  end

  # Saves the edit with its requirements and media in one transaction: :updated, :invalid (the
  # project failed validation, so nothing is saved) or :refused as for a new project.
  def save_project_changes
    outcome = :invalid
    ProficientProject.transaction do
      replace_training_requirements
      raise ActiveRecord::Rollback unless @proficient_project.update(proficient_project_params)

      update_media
      outcome = :updated
    end
    outcome
  rescue Photo::Refused => e
    @photo_refusal = "#{I18n.t('errors.shop.projects.photos_refused_on_update')} #{e.message}"
    :refused
  rescue ActiveRecord::RecordInvalid => e
    refuse_training_requirement(e.record)
  end

  # Training requirements the form could not have sent (a level it does not offer, or no level) roll the whole
  # save back; the refused record's errors are shown with the project's.
  def refuse_training_requirement(refused)
    @proficient_project.errors.merge!(refused.errors) unless refused.equal?(@proficient_project)
    :invalid
  end

  def create_files
    return unless params["files"].present?
      params["files"].each do |f|
        @repo =
          RepoFile.new(file: f, proficient_project_id: @proficient_project.id)
        flash[:alert] = I18n.t("errors.shop.projects.files_not_pdf") unless @repo.save
      end
    
  end

  def set_proficient_project
    @proficient_project = ProficientProject.find(params[:id])
  end

  def set_training_categories
    @training_categories = Training.all.order(:name_en).pluck(:name_en, :id)
  end

  def set_files_photos_videos
    @photos = @proficient_project.photos.includes(image_attachment: :blob)
    @files = @proficient_project.repo_files.includes(file_attachment: :blob).order(created_at: :asc)
    @videos = @proficient_project.videos.processed.includes(video_attachments: :blob).order(created_at: :asc)
  end

  # The edit form always lists the project's whole requirement set; a request that
  # carries neither the list nor the form marker leaves the requirements alone.
  def replace_training_requirements
    return unless params[:training_requirements_id].present? || params[:training_requirements_managed].present?
    @proficient_project.replace_training_requirements(
      params[:training_requirements_id],
      params[:training_requirements_level]
    )
  end

  def update_media
    update_photos
    update_files
    @proficient_project.remove_ticked_videos(params["deletevideos"])
  end

  # New photos are added before any ticked one is removed, so a refused photo leaves the existing
  # photos untouched. Removing a record deletes only its row here; Active Storage deletes the
  # stored file after the surrounding transaction has committed, so a failed save keeps the files.
  def update_photos
    create_photos
    @proficient_project.remove_ticked(:photos, params["deleteimages"])
  end

  def update_files
    @proficient_project.remove_ticked(:repo_files, params["deletefiles"])

    Array(params["files"]).each do |f|
      repo = RepoFile.new(file: f, proficient_project_id: @proficient_project.id)
      next if repo.save
      flash[
        :alert
      ] = "Make sure you only upload PDFs for the project files, the PDFs were uploaded"
    end
  end

  def set_drop_off_location
    @drop_off_location = DropOffLocation.all.order(name: :asc)
  end
end
