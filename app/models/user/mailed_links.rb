# frozen_string_literal: true

# What MailedLink asks of an account, for the password reset, unlock, email confirmation and change of email links.
class User
  module MailedLinks
    extend ActiveSupport::Concern

    EMAIL_CHANGE_LIFETIME = 24.hours

    # A deleted account, which the default scope hides, takes no link.
    def link_open? = User.exists?(id)

    # What the link is made of: it stops working once this changes. new_email is for :email_change only.
    def link_payload(purpose, new_email: nil)
      return [id, new_email, email, token_version] if purpose == :email_change

      self.class.token_definitions.fetch(purpose).payload_for(self)
    end

    def link_lifetime(purpose)
      purpose == :email_change ? EMAIL_CHANGE_LIFETIME : self.class.token_definitions.fetch(purpose).expires_in
    end

    # The same token generate_token_for and generate_email_change_token make, with the expiry given.
    def sign_link(purpose, payload, expires_at:)
      verifier, name = link_signer(purpose)
      verifier.generate(payload, purpose: name, expires_at:)
    end

    private

    def link_signer(purpose)
      return [User::EMAIL_CHANGE_VERIFIER.call, :email_change] if purpose == :email_change

      definition = self.class.token_definitions.fetch(purpose)
      [definition.message_verifier, definition.full_purpose]
    end
  end
end
