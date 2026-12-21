# frozen_string_literal: true

# One unexpected error a user was shown a reference code for (ErrorReporting#error_reference): the error page of an
# unhandled exception, or a report_unexpected in a controller (flash messages, the /api/v1 JSON 500). Admins look a
# reference up on Admin::RecordedErrorsController, for when Airbrake is out of reach. Written by
# ErrorReporting::RecordedErrorSubscriber from the controller of the failed request.
#
# Only what finds the error is kept: no request parameters or bodies, no query string, headers, cookies, IP
# addresses or emails, and only the first line of the message, shortened. Rows are kept RETENTION and purged by
# RecordedErrorCleanupJob. The request id can be sent by the client (X-Request-Id), so two requests can share a
# reference.
class RecordedError < ApplicationRecord
  RETENTION = 30.days
  MESSAGE_LENGTH = 200
  PATH_LENGTH = 500
  LATEST_COUNT = 50
  # At most this many rows a minute: a burst of errors cannot fill the table.
  PER_MINUTE = 60
  # The write never waits longer than this on the database.
  WRITE_TIMEOUT = "500ms"
  # The source of an error raised before any controller ran (the error page's controller is the only one).
  MIDDLEWARE_SOURCE = "middleware"
  # Errors that say the database cannot be reached: the write would wait on the same database, so it is skipped.
  CONNECTIVITY_ERRORS = [
    ActiveRecord::ConnectionNotEstablished, ActiveRecord::ConnectionFailed, PG::ConnectionBad, PG::UnableToSend
  ].freeze

  belongs_to :user, -> { including_deleted }, optional: true, inverse_of: false

  scope :newest_first, -> { order(occurred_at: :desc, id: :desc) }

  class << self
    # The errors of a reference as a user quotes it (surrounding spaces ignored; a full request id finds its
    # reference), newest first; the latest LATEST_COUNT when no reference is given.
    def lookup(reference)
      reference = reference.to_s.strip
      found = reference.empty? ? limit(LATEST_COUNT) : where(reference: ErrorReporting.reference_for(reference))
      found.newest_first
    end

    # Records `error` with the request, action and the already loaded user of `controller`, in a savepoint (a failed
    # write leaves a caller's open transaction usable) and under WRITE_TIMEOUT. Returns the row, or nil when nothing
    # was written: a database connectivity error, or PER_MINUTE rows already written in the last minute (logged).
    # When the caller's transaction was already aborted by a database error, the savepoint itself raises and nothing is
    # recorded; the subscriber logs that and Airbrake still has the error.
    def record!(error, controller:, handled:)
      return if connectivity_error?(error)

      transaction(requires_new: true) do
        with_write_timeout { write(error, controller, handled) }
      end
    end

    # Rows older than RETENTION, deleted in batches; returns how many went. Running it again finds nothing more.
    def purge_old!(batch_size: 1000)
      where(occurred_at: ...RETENTION.ago).in_batches(of: batch_size).delete_all
    end

    private

    def write(error, controller, handled)
      details = request_details(controller.request)
      return skip_over_limit(details[:reference]) if where(occurred_at: 1.minute.ago..).count >= PER_MINUTE

      create!(**details, error_class: error.class.name, message: short_message(error), handled: handled,
                         occurred_at: Time.current, **controller_details(controller))
    end

    def connectivity_error?(error)
      while error
        return true if CONNECTIVITY_ERRORS.any? { |klass| error.is_a?(klass) }

        error = error.cause
      end
      false
    end

    # SET LOCAL lasts to the end of the transaction, so the caller's timeout is put back after the write; a failed
    # write rolls the savepoint back, which puts it back too.
    def with_write_timeout
      previous = connection.select_value("SHOW statement_timeout")
      connection.execute("SET LOCAL statement_timeout = #{connection.quote(WRITE_TIMEOUT)}")
      yield.tap { connection.execute("SET LOCAL statement_timeout = #{connection.quote(previous)}") }
    end

    def skip_over_limit(reference)
      Rails.logger.warn("RecordedError limit of #{PER_MINUTE} a minute reached: #{reference} not recorded")
      nil
    end

    # The error page (ErrorsController) runs on a copy of the failed request with the path set to /500 and the
    # method to GET; Rails keeps the original path (without the query string) and method in these two headers.
    def request_details(request)
      {
        request_id: request.request_id, reference: ErrorReporting.reference_for(request.request_id),
        path: (request.get_header("action_dispatch.original_path") || request.path).first(PATH_LENGTH),
        http_method: request.get_header("action_dispatch.original_request_method") || request.request_method
      }
    end

    # When the error page's own controller is the one in the error context, the request failed before any
    # controller ran (in a middleware), so there is no action and no user.
    def controller_details(controller)
      return { source: MIDDLEWARE_SOURCE, user_id: nil } if controller.is_a?(ErrorsController)

      { source: "#{controller.controller_path}##{controller.action_name}", user_id: loaded_user_id(controller) }
    end

    # The user the request already loaded (ApplicationHelper#loaded_user, Api::V1::BaseController#loaded_user):
    # never a lookup, so no query and no change to the session. A guest's new User has no id.
    def loaded_user_id(controller)
      controller.try(:loaded_user)&.id
    rescue StandardError => e
      Rails.logger.warn("RecordedError could not read the user: #{e.class}: #{e.message}")
      nil
    end

    def short_message(error)
      error.message.to_s.scrub.lines.first.to_s.squish.truncate(MESSAGE_LENGTH)
    end
  end
end
