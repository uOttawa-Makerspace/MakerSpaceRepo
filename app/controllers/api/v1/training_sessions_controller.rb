# frozen_string_literal: true

module Api
  module V1
    # Training sessions run by the caller. Contract: doc/api/v1/training_sessions.md.
    class TrainingSessionsController < BaseController
      before_action :require_staff!

      # The caller's OWN sessions, also for admins (as the legacy index does).
      def index
        sessions = TrainingSession.where(user_id: current_user.id)
                                  .includes(:training, :space, :certifications, :users)
        render json: sessions.map { |s| TrainingSessionSerializer.call(s) }
      end

      # Needs an Idempotency-Key header: a repeat with the same key gets the first response and creates
      # nothing more (see doc/api/v1/training_sessions.md).
      def create
        key = request.headers["Idempotency-Key"]
        return render_missing_idempotency_key unless ApiIdempotencyKey.acceptable?(key)

        digest = ApiIdempotencyKey.digest_of(request)
        previous = ApiIdempotencyKey.find_by(user: current_user, key: key)
        return replay(previous, digest) if previous

        input = CreateInput.new(params, current_user)
        return if refused_create?(input)
        return render_input_errors(input.errors) unless input.valid?

        session = build_session(input)
        created = ApiIdempotencyKey.record(user: current_user, key: key, digest: digest, status: 201) do
          session.save!
          { id: session.id }
        end
        return replay(ApiIdempotencyKey.find_by!(user: current_user, key: key), digest) unless created

        render json: { id: session.id }, status: :created
      end

      private

      # Renders the refusal and answers true when the caller may not open this session.
      def refused_create?(input)
        if input.foreign_instructor_denied?
          render_error(:forbidden, "Only an admin may choose another instructor", status: :forbidden)
          return true
        end
        refuse_unworkable_space(input.space)
      end

      def build_session(input)
        session = TrainingSession.new(input.attributes)
        course_name = CourseName.find_by(name: session.course)
        session.course_name = course_name if course_name
        session
      end

      def render_missing_idempotency_key
        render_error(:idempotency_key_required,
                     "This request needs an Idempotency-Key header. Reload the app and try again.",
                     status: :bad_request)
      end

      # The response the first request with this key got, or a refusal when the key came with another request.
      def replay(previous, digest)
        return render json: previous.response_body, status: previous.response_status if previous.same_request?(digest)

        render_error(:idempotency_key_reused,
                     "This Idempotency-Key was already used for a different request. Reload the app and try again.",
                     status: :unprocessable_content)
      end

      def render_input_errors(fields)
        render_error(:validation_failed, "Validation failed", status: :unprocessable_content, fields: fields)
      end

      # Parses and validates the create body; no database writes.
      class CreateInput
        FIELD_ORDER = %i[space_id training_id level course instructor_id user_ids].freeze
        # Model validation errors reported as input errors, with the input field each belongs to.
        RULE_FIELDS = { not_offered_in_space: :training_id, not_allowed: :level, too_long: :course }.freeze

        def errors = @errors.sort_by { |field, _| FIELD_ORDER.index(field) }.to_h

        def initialize(params, caller_user)
          @params = params
          @caller = caller_user
          @errors = {}
          @attributes = {}
        end

        # Staff can only name themselves; a different instructor is a 403, not a 422.
        def foreign_instructor_denied?
          raw = @params[:instructor_id]
          return false if raw.nil?

          !TrainingSession.new(user_id: integer(raw)).instructor_assignable_by?(@caller)
        end

        # The named space, or nil when space_id is missing, not an id or unknown.
        def space
          return @space if defined?(@space)

          id = integer(@params[:space_id])
          @space = id && Space.find_by(id: id)
        end

        def valid?
          space = find_space
          training = find_training
          level = check_level
          course = check_course
          instructor = find_instructor
          users = find_trainees
          check_rules(space, training, level, course)
          return false if @errors.any?

          @attributes = { user: instructor, space: space, training: training, level: level,
                          course: course }
          @user_ids = users
          true
        end

        # Preloads avatars: the user model validates them when the join rows are saved.
        def attributes
          @attributes.merge(users: User.where(id: @user_ids).includes(:avatar_attachment).to_a)
        end

        private

        # The finders return the error list instead of a record when the lookup failed.
        def record_or_nil(value) = value.is_a?(ApplicationRecord) ? value : nil

        def error(field, message) = (@errors[field] ||= []) << message

        def integer(raw)
          return raw if raw.is_a?(Integer)

          raw.is_a?(String) && raw.match?(/\A\d{1,18}\z/) ? raw.to_i : nil
        end

        def find_space
          error(:space_id, @params[:space_id].nil? ? "is required" : "must be an existing space") unless space
          space
        end

        def find_training
          raw = @params[:training_id]
          return error(:training_id, "is required") if raw.nil?

          id = integer(raw)
          (id && Training.find_by(id: id)) || error(:training_id, "must be an existing training")
        end

        def check_level
          level = @params[:level]
          error(:level, "is required") if level.nil?
          level
        end

        def check_course
          course = @params[:course]
          return course if course.nil? || course.is_a?(String)

          error(:course, "must be a string of at most 255 characters")
        end

        # The session's own rules (level allowed, training offered in the space, course length), reported
        # on the field the caller sent.
        def check_rules(space, training, level, course)
          candidate = TrainingSession.new(space: record_or_nil(space), training: record_or_nil(training),
                                          level: level&.to_s, course: course.is_a?(String) ? course : nil)
          candidate.valid?(:session_opening)
          candidate.errors.each do |e|
            field = RULE_FIELDS[e.type]
            error(field, e.message) if field && !@errors.key?(field)
          end
          report_blank_level(candidate) unless level.nil?
        end

        # A level that is sent but blank is not one of the levels (the model reports it as missing).
        def report_blank_level(candidate)
          return if @errors.key?(:level) || !candidate.errors.added?(:level, :blank)

          error(:level, candidate.errors.generate_message(:level, :not_allowed, levels: TrainingLevel::ALL.join(", ")))
        end

        def find_instructor
          raw = @params[:instructor_id]
          return @caller if raw.nil? || !@caller.admin?

          id = integer(raw)
          user = id && User.find_by(id: id)
          return user if user&.staff?

          error(:instructor_id, "must be a staff member")
        end

        def find_trainees
          raw = @params[:user_ids]
          return [] if raw.nil?
          return error(:user_ids, "must be a list of user ids") unless raw.is_a?(Array)

          ids = raw.map { |v| integer(v) }
          return error(:user_ids, "must be a list of user ids") if ids.any?(&:nil?)

          ids.uniq!
          missing = ids - User.where(id: ids).pluck(:id)
          return ids if missing.empty?

          error(:user_ids, "unknown user ids: #{missing.join(', ')}")
        end
      end
    end
  end
end
