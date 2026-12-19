# frozen_string_literal: true

require "httparty"

# Bounds the waits on Shopify. The Admin client (shopify_api) sends every request through HTTParty and gives it no way
# to pass a timeout, so Net::HTTP's defaults applied: up to 60 seconds to read an answer, which a slow store spends
# holding a Puma thread (homepage collections, a membership or locker checkout) or a job slot. The Admin API answers in
# well under a second, so 10 seconds to connect and 30 to read leave a slow day alone and still give a stuck call up,
# the same bounds as the Google clients (config/initializers/google_api_timeouts.rb). A timeout raises
# Net::OpenTimeout / Net::ReadTimeout (Timeout::Error), which the callers already handle as any other network failure.
# Only a bound is added: shopify_api sends each query once (tries: 1), so nothing is retried.
#
# HTTParty reads these defaults for every call made through HTTParty.get / .post and the like (HTTParty::Basement).
# shopify_api is the only gem in the bundle that makes such calls; a class that includes HTTParty keeps its own options.
module ShopifyHttpTimeouts
  OPEN_TIMEOUT = 10
  READ_TIMEOUT = 30
end

HTTParty::Basement.open_timeout(ShopifyHttpTimeouts::OPEN_TIMEOUT)
HTTParty::Basement.read_timeout(ShopifyHttpTimeouts::READ_TIMEOUT)
