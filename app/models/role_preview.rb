# frozen_string_literal: true

# An admin previewing the site as staff or as a regular user, to check what that role sees. The previewed
# role lives only in the cookie session, and this module is the only reader and writer of its key: nothing
# in the database changes, and the user's `role` column is never assigned (User#preview_as). Every role
# predicate of the session's user answers for it, in pages (ApplicationHelper#session_user), on the
# websocket (ApplicationCable::Connection) and for stock file URLs (StockFileGuard). While it lasts the
# site is read-only (ReadOnlyWhilePreviewing, DirectUploadAuthentication). Signing out or in starts a new
# session, which previews nothing. Bearer (JWT) requests never preview.
module RolePreview
  SESSION_KEY = :previewed_role

  # Whether the session holds a preview (its user is still checked by .apply).
  def self.active?(session)
    session[SESSION_KEY].present?
  end

  # The user with the session's previewed role applied (a user who may not preview it is left as is).
  def self.apply(session, user)
    user&.preview_as(session[SESSION_KEY])
  end

  def self.start(session, user, previewed_role)
    session[SESSION_KEY] = previewed_role
    Rails.logger.info "[ROLE_PREVIEW] User##{user.id} started previewing the site as '#{previewed_role}'"
  end

  def self.stop(session, user)
    previewed_role = session.delete(SESSION_KEY)
    Rails.logger.info "[ROLE_PREVIEW] User##{user.id} stopped previewing the site as '#{previewed_role}'"
  end

  # "as <role>" in the current language ("as a regular user", "en tant qu'utilisateur régulier").
  def self.as_role(previewed_role)
    I18n.t("role_previews.as_role.#{previewed_role}")
  end

  # Why a change was refused while previewing.
  def self.read_only_message(previewed_role)
    I18n.t("role_previews.read_only", as_role: as_role(previewed_role))
  end
end
