# frozen_string_literal: true

require Rails.root.join("lib/jwt_authenticator")

module ApplicationHelper
  # An uploaded image at one of its named variant sizes, or the upload itself when its type is not resized.
  def image_at_size(image, variant)
    ImageVariants.at_size(image, variant)
  end

  FORM_PAGE_ACTIONS = { "create" => "new", "update" => "edit" }.freeze

  # The path of the page being shown, for something that comes back to it. A page drawn by a refused create or update
  # is at the address the form was sent to, which answers no visit, so it is the form's own page when there is one.
  def shown_page_path
    return request.path if request.get? || request.head?

    form_page_path || request.path
  end

  # The new or edit page behind a create or update, nil when the action is neither or the page has no route.
  def form_page_path
    page = FORM_PAGE_ACTIONS[action_name]
    url_for(request.path_parameters.except(:format).merge(action: page, only_path: true)) if page
  rescue ActionController::UrlGenerationError
    nil
  end

  # The translated texts the page's JavaScript shows when a request fails and the server gave no reason
  # (see app/javascript/src/request_error.js), and the texts of the page widgets (tables, pickers, date
  # pickers; see app/javascript/src/page_locale.js) and what a form says while its files upload and why
  # the editor refuses a pasted file (see app/javascript/src/direct_uploads.js). Rendered as data
  # attributes of the layout's <html> element.
  def request_text_attributes
    {
      data: {
        request_failed: t("errors.generic.request_failed"),
        request_network: t("errors.generic.network"),
        request_copy_failed: t("errors.generic.copy_failed"),
        request_redirected: t("errors.generic.redirected"),
        upload_uploading: t("uploads.uploading"),
        upload_saving: t("uploads.saving"),
        upload_uploaded: t("uploads.uploaded"),
        upload_failed: t("uploads.failed"),
        upload_too_big: t("uploads.too_big"),
        upload_images_only: t("uploads.images_only"),
        upload_image_too_big: t("uploads.image_too_big"),
        upload_no_images: t("uploads.no_images"),
        widget_texts: t("widgets")
      }
    }
  end

  # A date worded in the current language with its own day rule: "November 3rd, 2026",
  # "1er novembre 2026", "3 novembre 2026" (see config/locales/number.rb).
  def issued_date(date)
    t("date.issued",
      day: t("date.day_ordinal", number: date.day),
      month: l(date, format: "%B"),
      year: date.year)
  end

  # The sort key of a date cell (data-sort-as): UTC ISO 8601, because the keys are compared as text.
  # Nil without a date.
  def date_sort_key(time) = time&.utc&.iso8601

  # The year-of-study choices 1 to 10 for a profile form, plus the user's current
  # year when it is another value (such as Alumni), so saving another field does
  # not blank it.
  def year_of_study_options(user)
    options = (1..10).map { |year| [year, year.to_s] }
    current = user.current_year_of_study
    options.unshift([current, current]) if current.present? && options.none? { |_, value| value == current }
    options
  end

  # Keys that are not about who is signed in and must survive the session
  # reset done on sign-in (sign-out keeps only the locale).
  SESSION_KEYS_KEPT_ON_SIGN_IN = ["locale", RepositoryUnlocks::SESSION_KEY.to_s, "order_id"].freeze

  # Every login path (HTML, JSON, SAML) goes through here, so the refusals live
  # here: a lock still in effect (refused only for the correct password, which is
  # checked without counting, so a locked account has its lock left alone and does not show
  # that it exists), a
  # deactivated account and an unconfirmed one. The caller words the
  # refusal from @sign_in_refusal (:locked, :inactive, :unconfirmed).
  def sign_in(username_email, password)
    result = CredentialAuthenticator.call(username_email, password)
    @sign_in_refusal = result.refusal
    user = result.user
    unless user.nil?
      # Lists belong to one member; a visitor who signs in keeps theirs.
      another_member = session.fetch(:user_id, user.id) != user.id
      cookies.delete(:recently_viewed) if another_member
      kept = session.to_hash.slice(*SESSION_KEYS_KEPT_ON_SIGN_IN)
      kept.delete(RepositoryUnlocks::SESSION_KEY.to_s) if another_member
      reset_session # new session id on privilege change (session fixation)
      kept.each { |key, value| session[key] = value }
      session[:user_id] = user.id
      session[:token_version] = user.token_version
      SessionAuthenticator.start(session) # a new session gets a full idle window
      reset_auth_memo # a user memoized earlier in this request (set_last_seen_at) is stale now
    end
    user
  end

  # " or wait 5 minutes" in the page's language, for the refusals the sign-in pages show.
  def page_lock_wait(user)
    wait = CredentialAuthenticator.lock_wait(user)
    wait ? I18n.t("sessions.refusals.or_wait", time: wait) : ""
  end

  def sign_out
    locale = session[:locale]
    reset_session
    session[:locale] = locale if locale
    cookies.delete(:recently_viewed) # the next person at this computer starts their own list
    reset_auth_memo
  end

  def current_user
    @user ||= session_user
    @user ||= jwt_user
    @user ||= User.new
  end

  # The signed-in user if this request already looked them up (session or token), else nil. Never looks them up:
  # no query and no change to the session. Error reporting reads it (RecordedError).
  def loaded_user
    @session_user || @jwt_user
  end

  # The cookie-session user, or nil. A session that is idle-expired (72h), whose
  # stored token_version no longer matches the user's (password changed/reset
  # elsewhere; a session without the key is version 0), or whose user was
  # deactivated is ended (SessionAuthenticator.valid_for?). A valid
  # session's idle window is extended here, whatever the controller, but only by
  # real user activity (user_activity?): background polling must not keep an
  # abandoned tab signed in forever. An admin's previewed role (RolePreview) is
  # applied here, so it holds for the cookie session only, never for a Bearer token.
  def session_user
    return @session_user if defined?(@session_user)

    @session_user = nil
    return nil if session[:user_id].blank?

    user = User.find_by(id: session[:user_id])
    if SessionAuthenticator.valid_for?(session, user)
      SessionAuthenticator.touch(session) if user_activity?
      @session_user = RolePreview.apply(session, user)
    else
      sign_out
    end
    @session_user
  end

  # A person using the app: opening a page or submitting something (any non-GET
  # request). Not a background poll. The browser says which a GET is: Sec-Fetch-Mode
  # is "navigate" for a page navigation and "cors"/"same-origin" for fetch() and
  # XHR, whatever Accept or X-Requested-With the script sends. Turbo Drive visits
  # are fetches too, so they are recognised by Turbo's own headers (not a frame
  # load, which is a partial page). A speculative load (prefetch/prerender) counts: it
  # happens while the person types an address or hovers a link, and activating it
  # sends no new request. A client that sends no Sec-Fetch-Mode (old browsers)
  # falls back to: not an XHR and answered with HTML.
  def user_activity?
    return true unless request.get? || request.head?

    mode = request.headers["Sec-Fetch-Mode"]
    return mode == "navigate" || turbo_visit? if mode.present?

    !request.xhr? && request.format.html?
  end

  def turbo_visit?
    request.headers["X-Turbo-Request-Id"].present? &&
      request.headers["Turbo-Frame"].blank?
  end

  # One of the current user's role flags, read at most once per request and only if
  # asked for (volunteer? and dev_program? are queries). The announcements bar's cache
  # keys on them, so a promotion or demotion changes what is rendered at once, not
  # after the entry's expiry.
  def role_flag(name)
    @role_flags ||= {}
    return @role_flags[name] if @role_flags.key?(name)

    @role_flags[name] = current_user.public_send(name)
  end

  def current_user_volunteer?
    role_flag(:volunteer?)
  end

  def current_user_dev_program?
    role_flag(:dev_program?)
  end

  # Whether the page loads the third-party accessibility widget: for visitors and members, never for
  # staff or admins, who see member records.
  def accessibility_widget?
    !role_flag(:staff?)
  end

  # The URL when it is an absolute http(s) link, else nil (for links that come from outside the app).
  def http_url(value) = FeedItems.web_url(value)

  # An http(s) URL made safe to put inside a quoted CSS url(), or nil.
  def css_url(value)
    http_url(value)&.gsub(/['()]/) { |c| format('%%%02X', c.ord) }
  end

  def signed_in?
    session_user.present? || has_valid_jwt?
  end

  def has_valid_jwt?
    jwt_user.present?
  end

  # The user a valid Bearer token authenticates. Not written to the session:
  # a Bearer request must not mint a cookie session.
  def jwt_user
    return @jwt_user if defined?(@jwt_user)

    @jwt_user = JwtAuthenticator.user_for(request.headers["Authorization"])
  end

  def locales_change
    locales = I18n.available_locales.clone
    locales.delete(I18n.locale)
    locales
  end

  def license_url
    {
      "Creative Commons - Attribution" => licenses_cca_path,
      "Creative Commons - Attribution - Share Alike" => licenses_ccasa_path,
      "Creative Commons - Attribution - No Derivatives" => licenses_ccand_path,
      "Creative Commons - Attribution - Non-Commercial" => licenses_ccanc_path,
      "Attribution - Non-Commercial - Share Alike" => licenses_ancsa_path,
      "Attribution - Non-Commercial - No Derivatives" => licenses_ancnd_path
    }
  end

  # Data attributes that make a button, link or form ask `message` before it acts (the
  # confirmation Stimulus controller). It asks on click.
  def confirmation_data(message)
    { controller: 'confirmation', action: 'click->confirmation#ask', confirmation_message_value: message }
  end

  # Options for a button that asks for confirmation: rendered disabled until the controller
  # connects and enables it, so a click before the page script has run cannot skip the prompt.
  # Splat it into the call and do not pass your own `disabled:` or `data:` next to it: the
  # later key would replace this one.
  def confirmation_options(message)
    { disabled: true, data: confirmation_data(message) }
  end

  private

  # Forget who was resolved earlier in this request (cookie user, current user,
  # Bearer user) so the next call looks again. Used when the session changes.
  def reset_auth_memo
    %i[@session_user @user @jwt_user @role_flags].each do |ivar|
      remove_instance_variable(ivar) if instance_variable_defined?(ivar)
    end
  end

  def page_title(curr_page = "", base_title: "MakerRepo")
    #base_title = "MakerRepo"
    curr_page.empty? ? base_title : curr_page + " | " + base_title
  end

  def youtube_video(url, title)
    render partial: "partials/streaming", locals: { url: url, title: title }
  end

  def no_container
    @no_container = true
  end

  def with_development_header
    @with_development_header = true
  end

  def with_volunteer_header
    @with_volunteer_header = true
  end
end

def rgba(color, opacity)
  "rgba(#{color.join(", ")}, #{opacity})"
end
