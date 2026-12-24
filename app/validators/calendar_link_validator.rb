# frozen_string_literal: true

# The link to an outside calendar (an ICS feed) must be one IcsFetcher would fetch: any other could be saved and
# would never show an event.
class CalendarLinkValidator < ActiveModel::EachValidator
  def validate_each(record, attribute, value)
    record.errors.add(attribute, :not_http_link) unless value.blank? || IcsFetcher.fetchable_url?(value)
  end
end
