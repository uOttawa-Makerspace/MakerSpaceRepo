# Be sure to restart your server when you modify this file.

# Configure parameters to be filtered from the log file. Use this to limit dissemination of
# sensitive information. See the ActiveSupport::ParameterFilter documentation for supported
# notations and behaviors.
# keycode is the code of a space or of a key.
# back_to and return_to name the page to go back to, a whole address that can hold a link's token in its query.
Rails.application.config.filter_parameters += %i[
  passw
  secret
  token
  _key
  crypt
  salt
  certificate
  otp
  ssn
  password
  keycode
  back_to
  return_to
]
