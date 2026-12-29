# frozen_string_literal: true

# Staging runs on a copy of production data, so its accounts belong to real people. A mail interceptor
# (registered in config/initializers/staging_mail_redirect.rb for every environment, active only in staging) sends
# every staging mail to one address instead: credentials.staging.mail_redirect_to, or the STAGING_MAIL_REDIRECT_TO
# environment variable when the credential is blank. The recipients it was meant for are named in the subject and in
# the X-Original-To header. Reply-To is moved to X-Original-Reply-To, so answering a redirected mail from that inbox
# cannot reach a member either. With no address set, staging sends nothing.
class StagingMailRedirect
  ADDRESS_KEY = "STAGING_MAIL_REDIRECT_TO"

  def self.delivering_email(message)
    new(message).redirect if Rails.env.staging?
  end

  def self.address
    (Rails.application.credentials.dig(Rails.env.to_sym, :mail_redirect_to).presence || ENV[ADDRESS_KEY].presence)
      &.strip.presence
  end

  def initialize(message)
    @message = message
  end

  def redirect
    address = self.class.address
    return hold unless address

    keep_original_addresses
    readdress(address)
  end

  private

  # The recipients and Reply-To it was meant for, in headers and the subject, for whoever reads the inbox.
  def keep_original_addresses
    original = [*@message.to, *@message.cc, *@message.bcc].join(", ")
    @message.header["X-Original-To"] = original
    @message.header["X-Original-Reply-To"] = Array(@message.reply_to).join(", ").presence
    @message.subject = "[staging, for #{original}] #{@message.subject}"
  end

  def readdress(address)
    @message.to = address
    @message.cc = nil
    @message.bcc = nil
    @message.reply_to = nil
  end

  def hold
    @message.perform_deliveries = false
    Rails.logger.info("[StagingMailRedirect] mail not sent: neither mail_redirect_to nor #{ADDRESS_KEY} is set")
  end
end
