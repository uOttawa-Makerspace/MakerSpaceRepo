class Admin::DesignDaysController < AdminAreaController
  # https://api.rubyonrails.org/v7.2/classes/ActiveStorage/SetCurrent.html
  # Sets url options for disk service to generate public urls
  include ActiveStorage::SetCurrent

  before_action :load_current_design_day, only: :data
  before_action :make_variables, only: %i[show update data]
  skip_before_action :current_user, only: :data
  skip_before_action :ensure_admin, only: :data
  skip_authorization only: :data, reason: "Public: the Design Day app reads the schedule without signing in"

  # This is a singular resource: create, index, delete are disabled.
  # only show and update are supported.

  def show
  end

  def data
    # https://api.rubyonrails.org/classes/ActiveModel/Serializers/JSON.html#method-i-as_json
    render json:
             @design_day.as_json(
               include: [:design_day_schedules],
               methods: %i[semester year floorplan_urls floorplan_titles] # call methods on DesignDay
             )
  end

  def update
    if @design_day.update(design_day_params)
      store_floorplan_details
      @design_day.prepare_floorplan_previews_later
      flash[:notice] = I18n.t("admin_pages.design_days.flash.updated")
      redirect_to admin_design_day_path(day: selected_day)
    else
      flash.now[:alert] = I18n.t("admin_pages.design_days.flash.not_updated")
      render :show, status: :unprocessable_content
    end
  end

  private

  # Each floorplan's title and day, typed beside it in the form, go in its file's metadata.
  def store_floorplan_details
    titles = params[:design_day][:floorplan_title] || []
    days = params[:design_day][:floorplan_day] || []
    @design_day.floorplans.each_with_index do |floorplan, index|
      # Hopefully this doesn't get obliterated by some routine cleanup or post-processing?
      floorplan.blob.update(
        metadata:
          floorplan.blob.metadata.merge(
            floorplan_title: titles[index],
            floorplan_day: days[index].presence || "1"
          )
      )
    end
  end

  def selected_day
    (params[:selected_day] || params[:day]).presence_in(%w[1 2]) || "1"
  end

  # The public read never creates the row.
  def load_current_design_day
    @design_day = DesignDay.current
  end

  def make_variables
    @design_day ||= DesignDay.instance
    @selected_day = selected_day
    @design_day_schedules =
      @design_day.design_day_schedules.group_by(&:event_for)
    DesignDaySchedule.event_fors.each_key do |t|
      # make sure the others exist
      @design_day_schedules[t] ||= []
    end

    # DesignDaySchedule.event_fors.each_key do |t|
    #   @design_day_schedules << @design_day.design_day_schedules.build(event_for: t)
    # end
  end

  def design_day_params
    params.require(:design_day).permit(
      :day,
      :is_live,
      :sheet_key,
      :show_floorplans,
      :show_floorplans_day2,
      floorplans: [],
      design_day_schedules_attributes: %i[
        id
        start
        end
        ordering
        title_en
        title_fr
        event_for
        _destroy
      ]
    )
  end
end
