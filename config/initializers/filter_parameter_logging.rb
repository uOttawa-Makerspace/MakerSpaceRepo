# Be sure to restart your server when you modify this file.

# Configure parameters to be filtered from the log file. Use this to limit dissemination of
# sensitive information. See the ActiveSupport::ParameterFilter documentation for supported
# notations and behaviors.
# keycode is the code of a space or of a key.
# external_calendar and staff_needed_calendar are the addresses of linked calendars, in a form or a query
# (external_calendar[]); the names, colours and roles sent beside them are not filtered.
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
Rails.application.config.filter_parameters += [/\A(?:external_calendar|staff_needed_calendar)(?:\z|\[|%5B)/i]
