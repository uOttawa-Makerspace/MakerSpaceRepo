# frozen_string_literal: true

# What a mail job is given for a personal link: the record the link is for, what it is for, when it was asked for,
# and a fingerprint of what it is made from. The link itself is made when the mail is built, and lasts from the
# request.
#
# A record that answers link_open?, link_payload, link_lifetime and sign_link can be asked for one.
module MailedLink
  def self.request(record, purpose, **details)
    { record:, purpose:, details:, requested_at: Time.current,
      fingerprint: fingerprint(record.link_payload(purpose, **details)) }
  end

  # The token of a request, or nil when its link no longer applies: its time is over, the record takes no link any
  # more, or what the link is made from has changed since (a new password, a confirmed address).
  def self.token(request)
    record, purpose, details = request.values_at(:record, :purpose, :details)
    expires_at = request[:requested_at] + record.link_lifetime(purpose)
    return unless expires_at.future? && record.link_open?

    payload = record.link_payload(purpose, **details)
    record.sign_link(purpose, payload, expires_at:) if fingerprint(payload) == request[:fingerprint]
  end

  # Tells whether what the link is made from is the same, without holding it.
  def self.fingerprint(payload)
    key = Rails.application.key_generator.generate_key("mailed link fingerprint")
    OpenSSL::HMAC.hexdigest("SHA256", key, payload.to_json)
  end
  private_class_method :fingerprint
end
