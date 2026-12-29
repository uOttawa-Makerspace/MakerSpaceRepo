class GithubIssuesService
  TOKEN_EXPIRY_BUFFER = 300
  # The GitHub app settings under credentials.<env>.github.ceed_issues that client needs.
  CREDENTIAL_KEYS = %i[app_id private_key installation_id].freeze

  # Whether every CREDENTIAL_KEYS entry of `credentials` is set. Reads the credentials only; never calls GitHub.
  def self.configured?(credentials = Rails.application.credentials.dig(Rails.env.to_sym, :github, :ceed_issues) || {})
    CREDENTIAL_KEYS.all? { |key| credentials[key].present? }
  end

  # Send an issue and return the issue number
  def create_issue(reporter:, title:, body:)
    return {number: "111"} if Rails.env.test? || Rails.env.development?
    
    # Hardcoded lol
    repo = 'uOttawa-Makerspace/CEED-Issues'

    final_body = <<~BODY
      **Reported by:** #{reporter}
      
      ### Description
      #{body}
      
      ---
      *This issue was automatically generated from the application bug report form.*
    BODY

    client.create_issue(
      repo,
      title,
      final_body,
      { labels: %w[bug-report user-submitted] }
    )
  rescue Octokit::Error => e
    Rails.logger.error("GitHub API Error: #{e.message}")
    false
  end

  def initialize(target: nil)
    @target = target
    @token_expires = nil
    @client = nil
  end

  def client
    creds = Rails.application.credentials[Rails.env.to_sym].github.ceed_issues

    # Check if token needs renewal first
    if @token_expires.nil? ||
       Time.current.to_i >= @token_expires - TOKEN_EXPIRY_BUFFER
      
      # Clock skew, also good practice for general JWT
      now = Time.current.to_i
      jwt_payload = { iat: now - 60, exp: now + 540, iss: creds.app_id }
      # Read RSA private key from credentials
      private_key = OpenSSL::PKey::RSA.new(creds.private_key)
      # Sign JWT
      jwt = JWT.encode(jwt_payload, private_key, 'RS256')
      # Authenticate application with JWT
      app_client = Octokit::Client.new(bearer_token: jwt, connection_options: connection_options)
      # Get access token for organization
      access_token =
        app_client.create_app_installation_access_token(
          creds.installation_id
        ).token
      @token_expires = now + 3600
      # Authenticate as organization
      @client = Octokit::Client.new(access_token: access_token, connection_options: connection_options)
    end
    @client
    
  rescue Octokit::Error => e
    Rails.logger.error(e)
    raise
  end

  private

  # Seconds to open a connection to GitHub and to wait for each answer, for the token and the issue calls; Octokit's
  # own headers are kept. A new hash for each client: Octokit adds its middleware to the hash it is given.
  def connection_options
    Octokit::Default.connection_options.merge(request: { open_timeout: 5, timeout: 20 })
  end
end
