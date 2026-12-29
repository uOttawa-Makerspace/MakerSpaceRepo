# frozen_string_literal: true

# Older accounts hold their address with the capitals it was typed with. Every write through the model, update_columns
# included, lowers them, so an example that needs such an account writes the column past the model.
module StoredEmailHelper
  def store_email(user, address)
    User.where(id: user.id).update_all(["email = ?", address])
    user.reload
    raise "the address was stored as #{user.email.inspect}" unless user.email.to_s.bytes == address.bytes

    user
  end
end

RSpec.configure { |config| config.include StoredEmailHelper }
