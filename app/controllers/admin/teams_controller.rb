class Admin::TeamsController < AdminAreaController
  before_action :set_team,
                only: %i[
                  show
                  edit
                  update
                  add_member
                  remove_member
                  promote_member
                  demote_member
                ]
  before_action :set_team_member,
                only: %i[add_member remove_member promote_member demote_member]

  def index
    @teams = Team.order(name: :asc)
  end

  def show
    @team_members =
      @team.team_memberships.order(role: :desc).includes(:user).references(:user).merge(User.by_name)
  end

  def new
    @team = Team.new
  end

  def edit
    @captain_select = []
    captain = @team.captain
    @captain_select << [
      captain.name + " (" + captain.username + ")",
      captain.id
    ]

    team_memberships =
      @team
        .team_memberships
        .except(:captain)
        .includes(:user)
        .references(:user)
        .merge(User.by_name)
    team_memberships.each do |tm|
      @captain_select << [
        tm.user.name + " (" + tm.user.username + ")",
        tm.user.id
      ]
    end
  end

  def create
    captain = User.find_by(id: params[:captain])

    if captain.nil?
      redirect_to new_admin_team_path, alert: I18n.t("admin_pages.teams.flash.select_captain")
    else
      Team.create_with_captain!(team_params, captain)
      redirect_to admin_teams_path, notice: I18n.t("admin_pages.teams.flash.created")
    end
  rescue ActiveRecord::RecordInvalid => e
    redirect_to new_admin_team_path, alert: validation_message(e.record, "errors.admin.teams.not_created")
  end

  def update
    tm = @team.team_memberships.find_by(user_id: params[:captain])
    if tm.nil?
      return(
        redirect_to edit_admin_team_path,
                    alert: I18n.t("admin_pages.teams.flash.captain_not_member")
      )
    end

    @team.update_with_captain!(team_params, tm)
    redirect_to admin_teams_path, notice: I18n.t("admin_pages.teams.flash.updated")
  rescue ActiveRecord::RecordInvalid => e
    redirect_to edit_admin_team_path, alert: validation_message(e.record, "errors.admin.teams.not_updated")
  end

  def add_member
    if TeamMembership.roles.key?(params[:role])
      tm = TeamMembership.new(user_id: @member.id, team_id: @team.id, role: params[:role])
      write_flash(tm, "errors.admin.teams.member_not_added", I18n.t("admin_pages.teams.flash.member_added")) do
        tm.refusing_second_captain { tm.save }
      end
    else
      flash[:alert] = I18n.t("errors.admin.teams.role_unknown")
    end

    redirect_to admin_team_path(@team.id)
  end

  def remove_member
    tm = @team.team_memberships.where(user_id: @member.id).first

    if tm.nil?
      flash[:alert] = I18n.t("admin_pages.teams.flash.member_not_in_team")
    elsif tm.role_captain?
      flash[:alert] = I18n.t("admin_pages.teams.flash.captain_not_removable")
    else
      tm.destroy
      flash[:notice] = I18n.t("admin_pages.teams.flash.member_removed")
    end

    redirect_to admin_team_path(@team.id)
  end

  def promote_member
    tm = @team.team_memberships.where(user_id: @member.id).first

    if tm.nil?
      flash[:alert] = I18n.t("admin_pages.teams.flash.member_not_in_team")
    elsif tm.role_regular_member?
      tm.update(role: :lead)
      flash[:notice] = I18n.t("admin_pages.teams.flash.member_promoted")
    else
      flash[:alert] = I18n.t("errors.admin.teams.cannot_promote")
    end

    redirect_to admin_team_path(@team.id)
  end

  def demote_member
    tm = @team.team_memberships.where(user_id: @member.id).first

    if tm.nil?
      flash[:alert] = I18n.t("admin_pages.teams.flash.member_not_in_team")
    elsif tm.role_lead?
      tm.update(role: :regular_member)
      flash[:notice] = I18n.t("admin_pages.teams.flash.member_demoted")
    else
      flash[:alert] = I18n.t("errors.admin.teams.cannot_demote")
    end

    redirect_to admin_team_path(@team.id)
  end

  private

  def team_params
    params.require(:team).permit(:name)
  end

  def set_team
    @team = Team.find_by(id: params[:id])

    redirect_to admin_teams_path, alert: I18n.t("admin_pages.teams.flash.team_not_found") if @team.nil?
  end

  def set_team_member
    @member = User.find_by(id: params[:member_id])

    redirect_to admin_teams_path, alert: I18n.t("admin_pages.teams.flash.member_not_found") if @member.nil?
  end
end
