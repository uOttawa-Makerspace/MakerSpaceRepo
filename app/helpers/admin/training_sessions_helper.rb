# frozen_string_literal: true

module Admin::TrainingSessionsHelper
  def search(search)
    search.split("=").last.gsub("+", " ").gsub("%20", " ") if search.present?
  end

  # The trainer filter's options: each trainer's name, marked when the account is deleted (an <option>
  # holds text only, so the mark is the wording of DeletedAccountBadgeComponent rather than the badge).
  def trainer_filter_options(trainers)
    trainers.map { |trainer| [trainer_filter_label(trainer), trainer.id] }
  end

  private

  def trainer_filter_label(trainer)
    trainer.deleted? ? t("admin_area.training_sessions.deleted_trainer", name: trainer.name) : trainer.name
  end
end
