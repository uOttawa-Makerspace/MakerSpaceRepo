# frozen_string_literal: true

module Payments
  class ShopifyAdapter
    # Extended onto the Admin client by ShopifyAdapter.admin_client. The shopify_api gem puts Shopify's answer body in
    # the message of the HttpResponseError it raises for a non-2xx answer, and a draft-order or order answer can hold a
    # customer's name, email and invoice URL. The error is raised again, same class, status code and response, with
    # a message that has only the status, so logs, error reports and job failures never carry the body.
    module ClientErrors
      def query(**)
        super
      rescue ShopifyAPI::Errors::HttpResponseError => e
        raise e, "Shopify answered HTTP #{e.code}"
      end
    end
  end
end
