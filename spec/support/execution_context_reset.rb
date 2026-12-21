# ActiveJob keeps the running job in ActiveSupport::ExecutionContext, and
# rspec-rails only clears it for Rails-typed groups. Clear it around every
# example so a job performed earlier never shows up in a later error report.
RSpec.configure do |config|
  config.before { ActiveSupport::ExecutionContext.clear }
  config.after { ActiveSupport::ExecutionContext.clear }
end
