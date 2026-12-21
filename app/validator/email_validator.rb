class EmailValidator < ActiveModel::EachValidator
  # The number of single-character edits (insert, delete, substitute) between two strings, one row at a time.
  # https://medium.com/@ethannam/understanding-the-levenshtein-distance-equation-for-beginners-c4285a5604f0
  def levenshtein_distance(a, b)
    previous = (0..b.length).to_a
    a.each_char.with_index(1) do |a_char, a_index|
      current = [a_index]
      b.each_char.with_index(1) do |b_char, b_index|
        current << (a_char == b_char ? previous[b_index - 1] : [previous[b_index], current[b_index - 1], previous[b_index - 1]].min + 1)
      end
      previous = current
    end
    previous.last
  end

  CHECK_DOMAINS = %w[gmail.com yahoo.com hotmail.com outlook.com uottawa.ca].freeze

  # Counts a sign-up that submitted this address's domain (kept for a day). Called by the sign-up itself, never by
  # validation, so validating gives the same answer however often it runs.
  def self.note_sign_up_domain(address)
    domain = address.to_s.split("@").last
    return if domain.blank?

    key = domain_key(domain)
    Rails.cache.write(key, Rails.cache.read(key).to_i + 1, expires_in: 1.day)
  end

  def self.domain_key(domain) = "email_domain_#{domain}"

  def validate_each(record, attribute, value)
    return if value.blank?

    if !value.match?(URI::MailTo::EMAIL_REGEXP)
      record.errors.add(attribute, :invalid)
    elsif options.fetch(:typo_check, true)
      suggest_known_domain(record, attribute, value.split("@").last)
    end
  end

  private

  # A domain an earlier sign-up today submitted is trusted; otherwise one within 1 to 3 edits of a
  # well-known provider is reported as a probable typo.
  def suggest_known_domain(record, attribute, domain)
    return if CHECK_DOMAINS.include?(domain) || Rails.cache.read(self.class.domain_key(domain)).to_i.positive?

    correct_domain = CHECK_DOMAINS.find { |known| levenshtein_distance(domain, known).between?(1, 3) }
    record.errors.add(attribute, "Check your email domain. Did you mean #{correct_domain}?") if correct_domain
  end
end
