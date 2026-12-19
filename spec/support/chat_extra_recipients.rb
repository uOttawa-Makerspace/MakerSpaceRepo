# frozen_string_literal: true

# Setting.chat_extra_recipients defaults to fixed user ids (Setting::CHAT_EXTRA_RECIPIENTS_DEFAULT). In the test
# database those ids belong to whichever users the sequence happens to hand them to, so an example that posts a chat
# message under the default would mail a different set of people depending on how many users came before it.
#
# Examples that are not about the default save the setting empty with this context, so only the people the example
# sets up are mailed.
RSpec.shared_context "with no chat extra recipients" do
  before { Setting.set(Setting::CHAT_EXTRA_RECIPIENTS_KEY, "") }
end

module ChatExtraRecipientsHelpers
  # Creates one staff user at each default extra recipient id. The users sequence is first moved past the highest of
  # those ids, so no user created by the sequence (in this example or a later one) can be handed one of them; call it
  # before the example creates any other user.
  def create_default_chat_extra_recipients!
    ids = Setting::CHAT_EXTRA_RECIPIENTS_DEFAULT.split(",").map { |id| Integer(id) }
    ActiveRecord::Base.connection.execute(
      "SELECT setval('users_id_seq', GREATEST(#{ids.max}, (SELECT last_value FROM users_id_seq)))"
    )
    ids.map { |id| FactoryBot.create(:user, :staff, id: id) }
  end
end

RSpec.configure do |config|
  config.include ChatExtraRecipientsHelpers
end
