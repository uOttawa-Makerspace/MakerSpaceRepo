# frozen_string_literal: true

class DesignDay
  # Reads tabs of a Google Sheet with the Sheets API (values:batchGet), signed with an API key. The sheet must be
  # readable by anyone with the link, as the Design Day app already needs it to be. The key is
  # credentials.<env>.google_sheets.api_key, or the GOOGLE_SHEETS_API_KEY environment variable.
  class SheetSource
    # Google could not be read, or answered something other than the tabs asked for.
    class Error < StandardError; end

    # Google refused a range of the request: a tab the sheet does not have.
    class MissingTab < Error; end

    # How Google words a refused range ("Unable to parse range: 'DD3'"). Other 400s (a bad key) and 404s (no such
    # sheet) are errors of the whole request.
    MISSING_TAB_MESSAGE = /\AUnable to parse range/

    HOST = "sheets.googleapis.com"
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 10
    NETWORK_ERRORS = [Net::OpenTimeout, Net::ReadTimeout, SocketError, SystemCallError, OpenSSL::SSL::SSLError,
                      EOFError, JSON::ParserError].freeze

    def self.api_key
      Rails.application.credentials.dig(Rails.env.to_sym, :google_sheets, :api_key).presence ||
        ENV["GOOGLE_SHEETS_API_KEY"].presence
    end

    def self.configured?
      api_key.present?
    end

    # The values of each tab, by name, in one request. When a tab is missing Google refuses the whole request, so
    # each tab is then asked for alone and the missing ones are left out. Raises Error when Google cannot be read,
    # or when none of the tabs is found.
    def tabs(sheet_id, names)
      names.zip(batch(sheet_id, names)).to_h
    rescue MissingTab
      found = each_tab(sheet_id, names)
      raise Error, "Sheets has none of the tabs #{names.join(', ')}" if found.empty?

      found
    end

    private

    def batch(sheet_id, names)
      ranges = names.map { |name| "ranges=#{ERB::Util.url_encode(a1(name))}" }.join("&")
      found = Array(get("/v4/spreadsheets/#{sheet_id}/values:batchGet?#{ranges}")["valueRanges"])
      raise Error, "Sheets answered #{found.size} ranges for #{names.size} tabs" unless found.size == names.size

      found.map { |range| Array(range["values"]) }
    end

    def each_tab(sheet_id, names)
      names.each_with_object({}) do |name, found|
        values = tab(sheet_id, name)
        found[name] = values if values
      end
    end

    # The values of one tab, or nil when the sheet has no such tab.
    def tab(sheet_id, name)
      Array(get("/v4/spreadsheets/#{sheet_id}/values/#{ERB::Util.url_encode(a1(name))}")["values"])
    rescue MissingTab
      nil
    end

    # A whole tab as an A1 range: its quoted name.
    def a1(name)
      "'#{name.gsub("'", "''")}'"
    end

    def get(path)
      response = request("#{path}#{path.include?('?') ? '&' : '?'}key=#{ERB::Util.url_encode(self.class.api_key)}")
      raise MissingTab, "Sheets refused a range" if missing_tab?(response)
      raise Error, "Sheets answered #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body)
    rescue *NETWORK_ERRORS => e
      raise Error, "Sheets could not be read (#{e.class})"
    end

    def missing_tab?(response)
      return false unless response.code == "400"

      body = JSON.parse(response.body)
      body.is_a?(Hash) && body["error"].is_a?(Hash) && body["error"]["message"].to_s.match?(MISSING_TAB_MESSAGE)
    rescue JSON::ParserError
      false
    end

    def request(path_and_query)
      Net::HTTP.start(HOST, 443, use_ssl: true, open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        http.get(path_and_query)
      end
    end
  end
end
