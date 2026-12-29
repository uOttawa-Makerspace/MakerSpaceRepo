# frozen_string_literal: true

# The one login rule behind every password sign-in (HTML/JSON/SAML through
# ApplicationHelper#sign_in, and /api/v1/session): a lock still in effect is
# refused only for the correct password, which is checked without the failed-attempt
# bookkeeping (so a locked account has its lock and count left alone, and a wrong
# password gets the same bad-credentials answer as an unknown login; a lapsed timed
# lockout is cleared), then the password is checked with the failed-attempt bookkeeping
# (User.authenticate; a correct password stored at a lower bcrypt cost than the current one is
# stored again at the current cost), then the account answers for itself (User#sign_in_refusal:
# a deactivated account and an unconfirmed one are refused). No session or token work happens here; callers do their own.
#
# Result#user is the authenticated User or nil; Result#refusal is nil (bad
# credentials, or success), :locked, :inactive (deactivated: the name is a contract kept for the API
# error code account_inactive) or :unconfirmed. A login that matches no account still runs
# one dummy bcrypt comparison, so it costs about the same as a real check. Result#candidate is
# the account the login named (nil if none), fresh after a failed attempt, so
# callers can word the refusal (lock wait, attempts) without looking it up again.
class CredentialAuthenticator
  Result = Struct.new(:user, :refusal, :candidate, keyword_init: true)

  def self.call(login, password)
    candidate = User.username_or_email(login)
    lock_answer = answer_for_lock(candidate, password)
    return lock_answer if lock_answer

    compare_dummy(password) if candidate.nil?

    user = User.authenticate(login, password)
    # Bad credentials: User.authenticate counted the failure on its own instance.
    return Result.new(candidate: refetch(candidate)) unless user

    # The password was correct, whatever the account's state: a hash at a lower cost is stored again at the current one.
    user.rehash_password!(password.to_s)
    result_for(user)
  end

  # A lock still in effect answers on its own: the correct password is refused as locked, and a
  # wrong one gets the bad-credentials answer with nothing counted and nothing saying the account
  # exists. A lapsed timed lockout is cleared and the sign-in goes on (nil).
  def self.answer_for_lock(candidate, password)
    return unless candidate&.locked?
    return locked_answer(candidate, password) if candidate.lock_in_effect?

    candidate.update_columns(locked: false, auth_attempts: 0)
    nil
  end
  private_class_method :answer_for_lock

  def self.locked_answer(candidate, password)
    return Result.new unless candidate.authenticate_password(password)

    Result.new(refusal: :locked, candidate: candidate)
  end
  private_class_method :locked_answer

  # The correct password was given: the account's own answer (User#sign_in_refusal) decides, so a deactivated
  # account is refused first, then an unconfirmed one.
  def self.result_for(user)
    refusal = user.sign_in_refusal
    return Result.new(refusal: refusal, candidate: user) if refusal

    Result.new(user: user, candidate: user)
  end
  private_class_method :result_for

  # The failed attempt was counted on another instance: re-read the row, bypassing the
  # query cache. A user deleted (hard or soft) since the lookup is no candidate at all,
  # so the caller answers plain invalid credentials.
  def self.refetch(candidate)
    return nil unless candidate

    fresh = User.uncached { User.unscoped.find_by(id: candidate.id) }
    fresh unless fresh.nil? || fresh.deleted
  end
  private_class_method :refetch

  # One bcrypt comparison against a fixed hash made once at the app's cost, so a login that
  # matches no account costs about the same as a real check.
  def self.compare_dummy(password)
    @dummy_password ||= BCrypt::Password.create(SecureRandom.hex(16))
    @dummy_password == password.to_s
  end
  private_class_method :compare_dummy

  # How long a timed (brute-force) lockout still lasts, in the current language; nil for an
  # admin lock, which has no meaningful wait (99 years, or no end).
  def self.lock_wait(user)
    return unless user&.timed_lockout?

    ActionController::Base.helpers.distance_of_time_in_words(user.locked_until, Time.current)
  end

  # " or wait 5 minutes", the end of the English refusal that programs read; "" without a wait.
  def self.lock_wait_suffix(user)
    wait = lock_wait(user)
    wait ? " or wait #{wait}" : ""
  end

  # The refusal of a locked account that programs read, from the site's JSON sign-in and from /api/v1: English
  # whatever the request asks for, apart from the length of the wait.
  def self.locked_message(user, support_email:)
    "Your account has been locked due to too many failed login attempts. Use the unlock link in your email or " \
      "contact an administrator at #{support_email} to unlock your account#{lock_wait_suffix(user)}."
  end
end
