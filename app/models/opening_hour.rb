class OpeningHour < ApplicationRecord
  include Translatable

  translates :notes, :target

  belongs_to :contact_info

  DAYS = %w[sunday monday tuesday wednesday thursday friday saturday].freeze

  # constants lol
  enum :closed_all_week, %i[open closed hidden], suffix: true, validate: { allow_nil: true }
  enum :sunday_closed_all_day, %i[open closed hidden], suffix: true, validate: { allow_nil: true }
  enum :monday_closed_all_day, %i[open closed hidden], suffix: true, validate: { allow_nil: true }
  enum :tuesday_closed_all_day, %i[open closed hidden], suffix: true, validate: { allow_nil: true }
  enum :wednesday_closed_all_day, %i[open closed hidden], suffix: true, validate: { allow_nil: true }
  enum :thursday_closed_all_day, %i[open closed hidden], suffix: true, validate: { allow_nil: true }
  enum :friday_closed_all_day, %i[open closed hidden], suffix: true, validate: { allow_nil: true }
  enum :saturday_closed_all_day, %i[open closed hidden], suffix: true, validate: { allow_nil: true }

  default_scope -> { order(:id) }

  validate :header_present, if: :header_required?

  # The days a visitor sees, in week order: [day name, closed (true/false), opening, closing] as
  # a hash. Hidden days are left out, and so is an open day with no time at all. Times are
  # "HH:MM" strings or nil; the table does not require both times to be saved.
  def visible_days
    DAYS.filter_map { |day| visible_day(day) }
  end

  delegate :tag, to: "ApplicationController.helpers"

  private

  # A block is named by its header, in either language (the pages show the one there is). A stored
  # block with nothing in it and no header stays saveable, so its contact can still be edited.
  def header_required?
    [target_en, target_fr].all?(&:blank?) && (header_removed? || filled_in?)
  end

  def header_removed?
    [target_en_in_database, target_fr_in_database].any?(&:present?)
  end

  def filled_in?
    [notes_en, notes_fr].any?(&:present?) || [nil, "open"].exclude?(closed_all_week) ||
      DAYS.any? { |day| day_filled_in?(day) }
  end

  def day_filled_in?(day)
    [nil, "open"].exclude?(self["#{day}_closed_all_day"]) ||
      self["#{day}_opening"].present? || self["#{day}_closing"].present?
  end

  def header_present
    errors.add(:base, :header_missing)
  end

  def visible_day(day)
    status = public_send("#{day}_closed_all_day")
    opening = public_send("#{day}_opening")&.strftime("%H:%M")
    closing = public_send("#{day}_closing")&.strftime("%H:%M")
    return if status == "hidden" || (status == "open" && opening.nil? && closing.nil?)

    { day: day, closed: status == "closed", opening: opening, closing: closing }
  end
end
