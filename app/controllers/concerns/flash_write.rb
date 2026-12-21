# frozen_string_literal: true

# One line for the usual "write, then flash the outcome" step of a controller action.
module FlashWrite
  extend ActiveSupport::Concern

  private

  # Flashes `notice` when the block returns true, otherwise the sentence at `key` and the validation messages.
  # RecordInvalid names the failing record (a validation outcome, not reported). InvalidForeignKey is reported,
  # then flashed as "still in use" for a delete (`destroy: true`) or "record missing" for a save.
  def write_flash(record, key, notice, destroy: false)
    if yield
      flash[:notice] = notice
    else
      flash[:alert] = validation_message(record, key)
    end
  rescue ActiveRecord::RecordInvalid => e
    flash[:alert] = validation_message(e.record, key)
  rescue ActiveRecord::InvalidForeignKey => e
    flash_foreign_key_refusal(e, key, destroy:)
  end

  def flash_foreign_key_refusal(error, key, destroy:)
    report_unexpected(error, source: "write_flash", key: key)
    reason = destroy ? "still_in_use" : "record_missing"
    flash[:alert] = [I18n.t(key), I18n.t("errors.admin.#{reason}")].join(" ")
  end
end
