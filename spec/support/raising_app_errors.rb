# frozen_string_literal: true

# Rails 8.1 renders application errors as a 500 page in request specs. `get_raising_app_errors` makes the
# request with them raised to the example instead, and puts the previous setting back afterwards.
module RaisingAppErrors
  def get_raising_app_errors(*args, **kwargs)
    env_config = Rails.application.env_config
    previous = env_config["action_dispatch.show_exceptions"]
    begin
      env_config["action_dispatch.show_exceptions"] = :none
      get(*args, **kwargs)
    ensure
      env_config["action_dispatch.show_exceptions"] = previous
    end
  end
end

RSpec.configure do |config|
  config.include RaisingAppErrors, type: :request
end
