# frozen_string_literal: true

# The names whose values are never written out, one list for the request log, inspected records, logged queries
# (config/initializers/filter_parameter_logging.rb) and error reports (config/initializers/airbrake.rb). To Rails a
# name is a part of a parameter's or column's name, in any case.
module FilteredNames
  # keycode is the code of a space or of a key.
  # back_to and return_to name the page to go back to, a whole address that can hold a link's token in its query.
  PARTS = %i[
    passw secret token _key crypt salt certificate otp ssn password keycode back_to return_to
    card_number student_id student_number emplid ics_url calendar_url flag_message flag_msg
    emergency_contact phone_number telephone guardian signature participant_name additional_info
    scorm_state suspend_data comments_from_learner
  ].freeze

  PATTERNS = [
    # The buyer's part of an order webhook, whose body is the request's parameters, as whole names. landing_site can be
    # the address of the buyer's invoice. CustomWebhooksController adds the order's e-mail for its own requests.
    /\A(?:customer|billing_address|shipping_address|contact_email|phone|browser_ip|client_details)\z/,
    /\A(?:note_attributes|payment_details|receipt|order_status_url|landing_site)\z/,
    # external_calendar and staff_needed_calendar are the addresses of linked calendars, in a form or a query
    # (external_calendar[]); the names, colours and roles sent beside them are not filtered.
    /\A(?:external_calendar|staff_needed_calendar)(?:\z|\[|%5B)/i,
    # rfid is the card number a tap box sends.
    /\A(?:code|rfid|details|payload)\z/,
    # Texts written about a person.
    /comments\z/,
    /(?:\A|_)notes?\z/,
    /\A(?:(?:denial|demotion)_)?reason\z/,
    /\Aquestion_\d+\z/,
    /\Asupervisor(?:_names|_contacts|_background)?\z/,
    # Copies of whole rows kept by data migrations.
    /\A(?:row_data|task_row|quote_row|keeper_before|keeper_after)\z/
  ].freeze

  ALL = [*PARTS, *PATTERNS].freeze

  # The same list for airbrake-ruby, which takes a text or a symbol as a whole name: a part of a name is a pattern.
  def self.patterns
    [*PARTS.map { |name| /#{name}/i }, *PATTERNS]
  end
end
