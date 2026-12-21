# frozen_string_literal: true

# Staging mail goes to one inbox, never to the real people in its copied data (see app/models/staging_mail_redirect.rb).
# Registered everywhere so specs exercise it; it changes nothing outside the staging environment.
Rails.application.config.to_prepare do
  ActionMailer::Base.register_interceptor(StagingMailRedirect)
end
