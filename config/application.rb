require_relative "boot"

require "rails/all"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module MakerSpaceRepo
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 7.2

    # Failed requests (404, 422, 500) are answered by ErrorsController, in the user's
    # locale and with a reference code. Rails does not consult public/*.html when
    # exceptions_app is set; if ErrorsController itself fails, Rails sends its plain text
    # failsafe response. public/404.html, 422.html and 500.html are kept because a reverse
    # proxy may serve them (for example for 502 or 504 when the app is down).
    config.exceptions_app = routes

    # Assigning an attr_readonly attribute on a persisted record raises
    # ActiveRecord::ReadonlyAttributeError instead of being silently dropped on save
    # (User#deactivated_at, OrderItem#proficient_project_id, WalkInSafetySheet#supervisor_names and #supervisor_contacts).
    config.active_record.raise_on_assign_to_attr_readonly = true

    # Lets a locale file set how an attribute's errors read in full: the whole sentences listed in
    # config/locales/model-error-sentences.yml are shown without the attribute's name in front.
    config.active_model.i18n_customize_full_message = true

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")
    # config.before_configuration do
    #   env_file = File.join(Rails.root, "config", "local_env.yml")
    #   if File.exist?(env_file)
    #     YAML
    #       .safe_load(File.open(env_file))
    #       .each { |key, value| ENV[key.to_s] = value }
    #   end
    # end

    # Settings in config/environments/* take precedence over those specified here.
    # Application configuration can go into files in config/initializers
    # -- all .rb files in that directory are automatically loaded after loading

    # the framework and any gems in your application.
    # Set Time.zone default to the specified zone and make Active Record auto-convert to this zone.
    # Run "rake -D time" for a list of tasks for finding time zone names. Default is UTC.
    config.time_zone = "Eastern Time (US & Canada)"

    config.active_storage.variant_processor = :vips
    # Proxy active storage downloads through the server (and so through the CDN)
    config.active_storage.resolve_model_to_route = :rails_storage_proxy

    # Use a real queuing backend for Active Job (and separate queues per environment).
    config.active_job.queue_adapter = :solid_queue
    config.solid_queue.connects_to = { database: { writing: :queue } }
    config.solid_queue.logger = ActiveSupport::Logger.new(STDOUT)

    # The queue dashboard (Mission Control Jobs, /solid_queue) is part of the admin area: its controllers inherit
    # AdminAreaController, so only a signed-in admin gets in. Its own HTTP basic password is off in every
    # environment (the mission_control credentials are no longer read).
    config.mission_control.jobs.base_controller_class = "AdminAreaController"
    config.mission_control.jobs.http_basic_auth_enabled = false

    # The default locale is :en and all translations from config/locales/*.rb,yml are auto loaded.
    # config.i18n.load_path += Dir[Rails.root.join('my', 'locales', '*.{rb,yml}').to_s]
    # config.i18n.default_locale = :de
  end
end

# The test environment has made-up credentials (config/test_credentials.rb). Set here rather than in
# config/environments/test.rb, which a rake task has not loaded yet when it reads database.yml.
if Rails.env.test?
  require_relative "test_credentials"
  Rails.application.credentials = TestCredentials.new
end
