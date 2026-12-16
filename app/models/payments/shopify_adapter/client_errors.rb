# frozen_string_literal: true

module Payments
  class ShopifyAdapter
    # Extended onto the Admin client by ShopifyAdapter.admin_client. The shopify_api gem puts Shopify's answer body in
    # the message of the HttpResponseError it raises for a non-2xx answer, and in the message of the JSON::ParserError
    # for an answer that is not JSON; a draft-order or order answer can hold a customer's name, email and invoice URL.
    # The error is raised again, same class (and for HTTP errors the same code and response), with a message that has
    # only the status. `cause: nil` because the original, with the body in its message, would otherwise ride along as
    # the cause, and error trackers send the cause chain.
    module ClientErrors
      def query(**)
        super
      rescue ShopifyAPI::Errors::HttpResponseError => e
        raise e, "Shopify answered HTTP #{e.code}", cause: nil
      rescue JSON::ParserError => e
        raise e, "Shopify sent an answer that is not JSON", cause: nil
      end
    end
  end
end
