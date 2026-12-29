# frozen_string_literal: true

# The Rails.error subscribers, the Airbrake filter and the mark on Airbrake's Active Job hook
# (app/models/error_reporting/). They are added in to_prepare, which runs once at boot and again after each code reload
# in development: the instances of the old classes are taken out first, so there is exactly one of each subscriber and
# of the filter. The hook's module is not taken out: each reload prepends the new copy beside the old ones, and every
# copy only sets the same mark.
error_subscribers = []
Rails.application.config.to_prepare do
  error_subscribers.each { |subscriber| Rails.error.unsubscribe(subscriber) }
  error_subscribers = [ErrorReporting::AirbrakeSubscriber.new, ErrorReporting::RecordedErrorSubscriber.new]
  error_subscribers.each { |subscriber| Rails.error.subscribe(subscriber) }

  require "airbrake/rails/active_job"
  Airbrake::Rails::ActiveJob.singleton_class.prepend(ErrorReporting::AirbrakeJobHook)

  if Airbrake.configured?
    Airbrake.delete_filter(ErrorReporting::AirbrakeRequestReferenceFilter)
    Airbrake.add_filter(ErrorReporting::AirbrakeRequestReferenceFilter.new)
  end
end
