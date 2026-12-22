# frozen_string_literal: true

# The pages that follow a live stream (turbo_stream_from) are staff pages: the staff dashboard tables and the tap box
# console. The channel behind them lets only staff and admins subscribe. A stream for other people needs a channel of
# its own, not a subclass of Turbo::StreamsChannel, that says who may follow it (turbo_stream_from ..., channel: ...).
#
# The module is in lib/ and required, not in app/, because the channel is not reloaded in development and the module
# would be: see direct_uploads_authentication.rb.
require Rails.root.join("lib/staff_only_streams")

Rails.application.config.to_prepare do
  Turbo::StreamsChannel.include StaffOnlyStreams
end
