# frozen_string_literal: true

module FormCrawl
  # What spec/requests/page_forms_spec.rb expects of the forms, and how it words a failure.
  module Expectations
    SCRIPT_FILTERS = "the page's script filters the list; nothing is asked of the server"

    # Fields a page sends that the server leaves unused on purpose: [action, field] => why.
    # A field name alone stands for every action; a record id at its end is written N.
    ON_PURPOSE = {
      "username_dont_autofill" => "a decoy for the browser's saved user name, so it stays out of the real fields",
      ["GET job_orders#admin", "computed_days"] => SCRIPT_FILTERS,
      ["GET job_orders#admin", "date_range"] => SCRIPT_FILTERS,
      ["GET job_orders#admin", "job_type_filter"] => SCRIPT_FILTERS,
      ["GET job_orders#admin", "job_status_filter"] => SCRIPT_FILTERS,
      ["GET job_orders#admin", "assigned_to_filter"] => SCRIPT_FILTERS,
      ["PUT lockers#price", "shopifyProductLink"] => "the page's script takes the product id from the link into value",
      ["POST admin/events#create", "event.start_time"] => "the page's script copies it into utc_start_time",
      ["POST admin/events#create", "event.end_time"] => "the page's script copies it into utc_end_time",
      ["PATCH sub_space_booking#update", "sub_space_booking.sub_space_booking_id"] => "the address names the booking"
    }.freeze

    ADVICE = {
      unused: "the server does not use this field. Rename it to what the action reads, permit it, remove it " \
              "from the form, or, if it is meant to be ignored, add it to ON_PURPOSE with the reason",
      nested: "the page writes a form inside another form; a browser drops the inner one and sends its fields " \
              "with the outer form. Move the inner form (or button_to) outside",
      error: "the request fails. Make the action answer with a message"
    }.freeze

    # Only on a page while somebody is in the space (World.sign_somebody_in): the sign out button of a row
    # (it names dropped_users[] in its address) and the box of a trainee. Staff and admins must send both.
    SOMEBODY_INSIDE = ["staff_dashboard#sign_out_users", "training_session_users[]"].freeze

    # The fewest different forms each role must still reach.
    FEWEST_FORMS = { guest: 10, regular: 18, owner: 35, staff: 60, admin: 180 }.freeze

    class << self
      # One sentence for each finding that is not on purpose.
      def complaints(role, findings)
        findings.reject { |finding| on_purpose?(finding) }.map { |finding| explain(role, finding) }
      end

      # One sentence for each form or field of SOMEBODY_INSIDE that the role did not send.
      def unsent(role, forms)
        return [] unless %i[staff admin].include?(role)

        sent = forms.flat_map { |_method, action, names, _button| [action, *names] }
        advice = "was not sent. Is somebody signed in to every space?"
        (SOMEBODY_INSIDE - sent).map { |what| "as #{role}: #{what} #{advice}" }
      end

      private

      def on_purpose?(finding)
        return false unless finding.kind == :unused

        field = finding.field.sub(/_\d+\z/, "_N")
        ON_PURPOSE.key?(field) || ON_PURPOSE.key?([finding.action, field])
      end

      def explain(role, finding)
        "#{where(role, finding).compact.join(', ')}: #{ADVICE.fetch(finding.kind)}."
      end

      def where(role, finding)
        form = "form #{finding.action}" unless finding.kind == :nested
        ["page #{finding.page}", "as #{role}", form, finding.field ? "field #{finding.field}" : finding.detail]
      end
    end
  end
end
