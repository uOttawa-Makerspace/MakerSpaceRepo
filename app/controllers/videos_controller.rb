class VideosController < DevelopmentProgramsController
  include AdminOnly
  include VideosHelper
  before_action :with_development_header
  before_action :ensure_admin
  before_action :set_video, only: %i[destroy]

  def index
    @videos_pp = Video.listed_under(:proficient_project)
    @videos_lm = Video.listed_under(:learning_module)
  end

  def new
    @proficient_projects =
      ProficientProject.all.order(created_at: :asc).pluck(:title, :id)
    @learning_modules =
      LearningModule.all.order(created_at: :asc).pluck(:title, :id)
    @new_video = Video.new
  end

  def create
    @video = Video.new(video_params.merge(processed: true))
    if @video.save
      flash[:notice] = "Video Uploaded"
      redirect_to videos_path
    else
      flash[:alert] = validation_message(@video, "errors.videos.not_uploaded")
      redirect_to new_video_path
    end
  end

  def destroy
    if @video.remove_file(params[:video_id])
      flash[:notice] = "Video Deleted."
    else
      flash[:alert] = I18n.t("errors.videos.not_deleted")
    end
    redirect_to videos_path
  end

  private

  def set_video
    @video = Video.find(params[:id])
  end

  def video_params
    params.require(:video).permit(
      :proficient_project_id,
      :learning_module_id,
      video: []
    )
  end
end
