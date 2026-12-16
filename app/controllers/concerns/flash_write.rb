# frozen_string_literal: true

# One line for the usual "write, then flash the outcome" step of a controller action.
module FlashWrite
  extend ActiveSupport::Concern

  private

  # Runs the write in the block and flashes `notice` when it succeeded. When it did not, flashes the
  # sentence at the i18n `key` followed by the record's validation messages (a write that raises
  # RecordInvalid, like the copy-on-edit of job services, options and groups, names the record that failed).
  # A database refusal because a row it points at is gone says so; for a delete (`destroy: true`) it is
  # because other records still point at the row.
  def write_flash(record, key, notice, destroy: false)
    if yield
      flash[:notice] = notice
    else
      flash[:alert] = validation_message(record, key)
    end
  rescue ActiveRecord::RecordInvalid => e
    flash[:alert] = validation_message(e.record, key)
  rescue ActiveRecord::InvalidForeignKey
    reason = destroy ? "still_in_use" : "record_missing"
    flash[:alert] = [I18n.t(key), I18n.t("errors.admin.#{reason}")].join(" ")
  end
end
