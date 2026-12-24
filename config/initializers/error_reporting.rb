# frozen_string_literal: true

# The Rails.error subscribers and the Airbrake filter (app/models/error_reporting/). They are added in to_prepare,
# which runs once at boot and again after each code reload in development: the instances of the old classes are
# taken out first, so there is always exactly one of each.
error_subscribers = []
Rails.application.config.to_prepare do
  error_subscribers.each { |subscriber| Rails.error.unsubscribe(subscriber) }
  error_subscribers = [ErrorReporting::AirbrakeSubscriber.new, ErrorReporting::RecordedErrorSubscriber.new]
  error_subscribers.each { |subscriber| Rails.error.subscribe(subscriber) }

  if Airbrake.configured?
    Airbrake.delete_filter(ErrorReporting::AirbrakeRequestReferenceFilter)
    Airbrake.add_filter(ErrorReporting::AirbrakeRequestReferenceFilter.new)
  end
end
