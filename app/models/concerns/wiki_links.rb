# frozen_string_literal: true

# The pages of the MakerRepo wiki linked in a record's (English) description. The learning module and proficient
# project pages show them embedded below the description.
module WikiLinks
  extend ActiveSupport::Concern

  WIKI_HOST = "wiki.makerepo.com"

  # Every address in the description, whatever it points to.
  def extract_urls
    URI.extract(description.to_s)
  end

  # The web pages of the wiki, or of one of its language subdomains, among them.
  def extract_valid_urls
    extract_urls.uniq.select { |url| wiki_page?(url) }
  end

  private

  # An address that cannot be parsed ("mailto:" with nothing after it) is no page. URI::HTTP covers https too.
  def wiki_page?(url)
    uri = URI.parse(url)
    uri.is_a?(URI::HTTP) && ".#{uri.host}".end_with?(".#{WIKI_HOST}")
  rescue URI::Error
    false
  end
end
