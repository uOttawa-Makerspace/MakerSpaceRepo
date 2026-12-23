# frozen_string_literal: true

# Rows the application creates by itself while it serves a request, which an example cannot
# capture at creation. In a transactional example they are rolled back; in a non-transactional
# one (real second connections) they are COMMITTED and would be seen by the next examples on the
# same worker. Empty the table after every such example: rate_limit_counters, where the sign-in
# and reauth limits count (a 429 on the next login).
RSpec.configure do |config|
  config.after(:each) do
    next if respond_to?(:use_transactional_tests) && use_transactional_tests

    RateLimitCounter.delete_all
  end
end
