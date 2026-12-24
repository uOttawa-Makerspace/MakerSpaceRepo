# Be sure to restart your server when you modify this file.

# Configure parameters to be filtered from the log file. Use this to limit dissemination of
# sensitive information. See the ActiveSupport::ParameterFilter documentation for supported
# notations and behaviors.
# keycode is the code of a space or of a key.
# Active Record takes the same list, so records that are inspected and the values in logged queries are filtered too:
# an entry also matches column names.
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
  card_number
  student_id
  student_number
  emplid
  ics_url
  calendar_url
  flag_message
  flag_msg
  emergency_contact
  phone_number
  telephone
  guardian
  signature
  participant_name
  additional_info
  scorm_state
  suspend_data
  comments_from_learner
]
# The buyer's part of an order webhook, whose body is the request's parameters. Whole names only: the e-mail of an
# order is filtered for those requests alone (CustomWebhooksController), since our own forms use that name too.
Rails.application.config.filter_parameters += [
  /\A(?:customer|billing_address|shipping_address|contact_email|phone|browser_ip|client_details|note_attributes)\z/,
  /\A(?:payment_details|order_status_url)\z/
]
Rails.application.config.filter_parameters += [/\A(?:external_calendar|staff_needed_calendar)(?:\z|\[|%5B)/i]
# rfid is the card number a tap box sends.
Rails.application.config.filter_parameters += [/\A(?:code|rfid|details|payload)\z/]
# Texts written about a person.
Rails.application.config.filter_parameters += [
  /comments\z/,
  /(?:\A|_)notes?\z/,
  /\A(?:(?:denial|demotion)_)?reason\z/,
  /\Aquestion_\d+\z/,
  /\Asupervisor(?:_names|_contacts|_background)?\z/
]
# Copies of whole rows kept by data migrations.
Rails.application.config.filter_parameters += [/\A(?:row_data|task_row|quote_row|keeper_before|keeper_after)\z/]
