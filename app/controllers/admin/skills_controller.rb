class Admin::SkillsController < AdminAreaController
  before_action :set_skill, only: %i[edit update destroy]

  def index
    @skills = Skill.all
  end

  def new
    @new_skill = Skill.new
  end

  def edit
  end

  def create
    @new_skill = Skill.new(skills_params)
    write_flash(@new_skill, "errors.admin.skills.not_created", t("admin_area.skills.flash.created")) { @new_skill.save }
    redirect_to admin_skills_path
  end

  def update
    write_flash(@skill, "errors.admin.skills.not_updated",
                t("admin_area.skills.flash.renamed")) { @skill.update(skills_params) }
    redirect_to admin_skills_path
  end

  def destroy
    if @skill.destroy
      flash[:notice] = t("admin_area.skills.flash.deleted")
    else
      flash[:alert] = validation_message(@skill, "admin_area.skills.flash.not_deleted")
    end
    redirect_to admin_skills_path
  end

  private

  def skills_params
    params.require(:skill).permit(:name)
  end

  def set_skill
    @skill = Skill.find(params[:id])
  end
end
