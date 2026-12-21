# frozen_string_literal: true

# A mail server that refuses every message, for specs that prove a saved change is not undone, and its page
# not turned into an error, by a mail that cannot be sent. The delivery method is registered for the block
# only and put back afterwards.
module FailingMailServer
  class Delivery
    def initialize(_settings)
    end

    def deliver!(_mail)
      raise Net::SMTPFatalError, "550 mail refused"
    end
  end

  def with_failing_mail_server
    previous = ActionMailer::Base.delivery_method
    ActionMailer::Base.add_delivery_method :always_failing, Delivery
    ActionMailer::Base.delivery_method = :always_failing
    yield
  ensure
    ActionMailer::Base.delivery_method = previous
    ActionMailer::Base.delivery_methods = ActionMailer::Base.delivery_methods.except(:always_failing)
  end
end
