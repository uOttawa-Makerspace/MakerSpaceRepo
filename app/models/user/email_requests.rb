# frozen_string_literal: true

# What may be said about an address someone types. A member is told only about their own: an address another
# account has is answered as a free one, and its owner is told by mail.
class User
  module EmailRequests
    extend ActiveSupport::Concern

    class_methods do
      # The accounts holding an address, whatever its letter case or the spaces around it. A deleted account is
      # left out unless the query is unscoped.
      def holding_email(address)
        where("lower(email) = ?", normalize_value_for(:email, address.to_s))
      end
    end

    def own_email?(address)
      self.class.normalize_value_for(:email, address.to_s) == self.class.normalize_value_for(:email, email)
    end
  end
end
