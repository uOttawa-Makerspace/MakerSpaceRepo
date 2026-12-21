# Helper to insert cloudflare turnstile captcha
module TurnstileHelper
  TURNSTILE_SITEVERIFY_ENDPOINT =
    'https://challenges.cloudflare.com/turnstile/v0/siteverify'.freeze

  # Single seam for "should we really call Cloudflare?". Off in the test env.
  def self.verification_enabled?
    !Rails.env.test?
  end

  def creds
    Rails.application.credentials[Rails.env.to_sym][:cloudflare][:turnstile]

    # Client side always pass, server side always fail
    # {
    #   site_key: "1x00000000000000000000AA",
    #   secret_key: "2x0000000000000000000000000000000AA"
    # }
  end

  def turnstile_tag(**options)
    options[:class] = ["cf-turnstile", options[:class]].compact.join(" ")
    options[:data] = (options[:data] || {}).merge(
      sitekey: creds[:site_key],
      controller: "turnstile",
      turnstile_unavailable_message_value: I18n.t("common.captcha_unavailable")
    )
    tag.div(**options)
  end

  def verify_turnstile
    return true unless TurnstileHelper.verification_enabled?
    response = post_turnstile_siteverify
    return false if response.nil?

    # Cloudflare does returns a body with explanation if a check fails, but all
    # we care about is the response. Not sure if we can rely on the HTTP status
    # code, so do parse for success json value
    parse_success(response.body)
  end

  private

  # The "success" value of Cloudflare's answer. A body that is not JSON (a gateway's error page) or not a JSON object
  # is a failed check, reported without its text. Anything else raised here is a bug and is not rescued.
  def parse_success(body)
    parsed = JSON.parse(body)
    return parsed['success'] if parsed.is_a?(Hash)

    report_unreadable_answer
  rescue JSON::ParserError
    report_unreadable_answer
  end

  def report_unreadable_answer
    Rails.logger.warn('Turnstile siteverify answer is not a JSON object')
    Rails.error.report(JSON::ParserError.new('the siteverify answer is not a JSON object'), handled: true,
                                                                                         severity: :warning,
                                                                                         context: { source: 'turnstile_siteverify' })
    false
  end

  # A network error or timeout reaching Cloudflare is reported and counts as a
  # failed check (nil), so the user sees the captcha error and can try again.
  def post_turnstile_siteverify
    Excon.post(
      TURNSTILE_SITEVERIFY_ENDPOINT,
      headers: {
        'Content-Type' => 'application/json'
      },
      body: {
        'secret' => creds[:secret_key],
        'response' => params['cf-turnstile-response'],
        'remoteip' => request.ip
      }.to_json
    )
  rescue Excon::Error => e
    Rails.error.report(e, handled: true, context: { source: 'turnstile_siteverify' })
    nil
  end
end
