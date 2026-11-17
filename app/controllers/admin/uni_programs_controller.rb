# frozen_string_literal: true

class Admin::UniProgramsController < AdminAreaController
  @cached_programs = nil

  def index
    @uni_programs = UniProgram.active
    @retired_programs = UniProgram.where(active: false).order(:faculty, :program, :level)
  end

  def current_programs
    file = Rails.root.join("lib/assets/programs.csv")
    return send_file(file, type: "text/csv") if file.exist?

    redirect_to admin_uni_programs_index_path, alert: I18n.t("errors.admin.uni_programs.programs_file_missing")
  end

  # Takes in a csv file, checks it and updates the programs from it; see UniProgram::Import. A missing or unusable
  # file is answered with a message naming the problem; any other error is raised.
  def import_programs
    file = params[:file]
    return upload_failed(t("admin_area.uni_programs.import_errors.not_csv")) unless csv_file?(file)

    result = UniProgram::Import.new(file.read, allow_new_faculties: params[:allow_new_programs].present?).run
    redirect_to admin_uni_programs_index_path, notice: upload_summary(result)
  rescue UniProgram::Import::Invalid => e
    upload_failed(e.message)
  end

  private

  def csv_file?(file)
    file.respond_to?(:original_filename) && File.extname(file.original_filename.to_s) == ".csv"
  end

  def upload_failed(problem)
    redirect_to admin_uni_programs_index_path, alert: t("admin_area.uni_programs.flash.upload_error", error: problem)
  end

  def upload_summary(result)
    t("admin_area.uni_programs.flash.upload_complete", found: result.found, added: result.added,
                                                         updated: result.updated, restored: result.restored, retired: result.retired)
  end
end
