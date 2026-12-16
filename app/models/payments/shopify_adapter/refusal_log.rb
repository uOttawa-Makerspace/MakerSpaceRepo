# frozen_string_literal: true

module Payments
  class ShopifyAdapter
    # Where Shopify's own words for a refusal (userErrors messages, e.g. "Draft order is locked") go: one line each in
    # the Rails server log, so an operator can see the reason, and nowhere else. Error messages, error reports and
    # sweep lines keep only codes, field names, counts and ids (DraftOrders.describe_user_errors). The messages can
    # quote the customer, so email addresses and URLs are masked before they are written.
    module RefusalLog
      EMAIL = /[^\s@<>"',;()]+@[^\s@<>"',;()]+\.[^\s@<>"',;()]+/
      URL = %r{https?://[^\s<>"']+}i

      # Whitespace runs (newlines included) become one space, so a message cannot start a line of its own in the log.
      def self.mask(text) = text.to_s.gsub(URL, "[url]").gsub(EMAIL, "[email]").gsub(/\s+/, " ").strip

      # One log line per userError message. `record`: a label for the record the operation is for, e.g.
      # "LockerRental 5" (nil when unknown); `gid`: the draft's gid (nil when creating: there is none).
      def self.call(operation:, user_errors:, gid: nil, record: nil)
        label = record || "no record"
        Array(user_errors).each do |error|
          message = error.is_a?(Hash) ? error["message"] : error
          Rails.logger.warn("Shopify refused #{operation} (#{label}, draft #{gid || 'none'}): #{mask(message)}")
        end
      end
    end
  end
end
