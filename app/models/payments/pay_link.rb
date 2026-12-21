# frozen_string_literal: true

module Payments
  # The address a member is sent to in order to pay: the payment page the provider returned for a draft. Only an https
  # address with a host is accepted; anything else is refused instead of being handed to a redirect or a link.
  module PayLink
    # The provider returned something that is not an https address.
    class Refused < StandardError; end

    # The https address as an URI. Raises Refused for a blank, malformed, non-https or host-less value.
    def self.https(value)
      uri = URI.parse(value.to_s)
      return uri if uri.is_a?(URI::HTTPS) && uri.host.present?

      raise Refused, "the payment page address is not an https address"
    rescue URI::InvalidURIError
      raise Refused, "the payment page address is not an address"
    end
  end
end
