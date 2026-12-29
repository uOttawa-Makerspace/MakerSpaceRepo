# frozen_string_literal: true

module ErrorReporting
  # Airbrake filter: puts the request id and the short reference users are shown on the
  # notice context of errors Airbrake's Rack middleware catches (the unhandled ones), so
  # a reference code finds the notice. Handled reports made with report_unexpected carry
  # the same two values in their own context. Added in config/initializers/error_reporting.rb
  # when Airbrake is configured.
  class AirbrakeRequestReferenceFilter
    def weight
      100
    end

    def call(notice)
      request = notice.stash[:rack_request]
      request_id = request.try(:request_id)
      return if request_id.blank?

      notice[:context][:request_id] = request_id
      notice[:context][:reference] = ErrorReporting.reference_for(request_id)
    end
  end
end
