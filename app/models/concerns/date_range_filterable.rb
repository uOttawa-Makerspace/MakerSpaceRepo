# frozen_string_literal: true

# Records filtered by the days they were made on.
module DateRangeFilterable
  extend ActiveSupport::Concern

  included do
    # Records made on any day from the first to the last, both included. A Date is a whole day in the app time
    # zone; a time is the whole day in its own zone.
    scope :created_on_days,
          ->(first_day, last_day) { where(created_at: first_day.beginning_of_day..last_day.end_of_day) }
  end
end
