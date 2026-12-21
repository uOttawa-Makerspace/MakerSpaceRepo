# frozen_string_literal: true

class DesignDay
  # A cached copy of the tabs of the Design Day sheet that the Design Day app shows: the presentations (DD1, DD2)
  # and the schedules and food (Other DD1, Other DD2). Every visitor reads this copy instead of asking Google, so
  # Google is asked at most once a minute however many people open the site. When Google cannot be read, the last
  # copy is kept and served.
  class Sheet
    TABS = ["DD1", "Other DD1", "DD2", "Other DD2"].freeze
    FRESH_FOR = 60.seconds
    # One request at a time asks Google; the others serve the copy there is. Longer than a slow answer from Google.
    REFRESH_CLAIM_FOR = 20.seconds
    KEEP_FOR = 1.day
    # What the admin form saves: the id of the sheet, as found in its link.
    ID_FORMAT = /\A[A-Za-z0-9_-]+\z/

    attr_reader :sheet_key

    # The sheet of the current design day.
    def self.current
      new(DesignDay.pick(:sheet_key))
    end

    def initialize(sheet_key, cache: Rails.cache, source: SheetSource.new)
      @sheet_key = sheet_key.to_s
      @cache = cache
      @source = source
    end

    def configured?
      sheet_key.match?(ID_FORMAT)
    end

    # { "fetched_at" => ISO 8601 time, "tabs" => { tab name => rows of cells } }. A tab the sheet does not have is
    # left out. Nil when there is no copy yet and Google cannot be asked right now, or when no API key is set.
    def copy
      return unless SheetSource.configured?

      cached = @cache.read(cache_key)
      return cached if fresh?(cached)

      (claim_refresh && refresh) || cached
    end

    # When the cached copy was fetched from Google; nil when there is no copy or its time cannot be read. Reads the
    # cache only: it never asks Google.
    def cached_at
      fetched_at(@cache.read(cache_key))
    end

    private

    def cache_key
      ["design_day_sheet", sheet_key]
    end

    # A copy whose time cannot be read is stale.
    def fresh?(cached)
      time = fetched_at(cached)
      time.present? && time > FRESH_FOR.ago
    end

    def fetched_at(cached)
      Time.iso8601(cached["fetched_at"].to_s) if cached.is_a?(Hash)
    rescue ArgumentError
      nil
    end

    def claim_refresh
      @cache.write([*cache_key, "refresh"], true, unless_exist: true, expires_in: REFRESH_CLAIM_FOR)
    end

    # Reads the tabs from Google and keeps them. On failure the error is reported and nil is returned, so the caller
    # serves the previous copy; the claim stays until it expires, so Google is not asked again before then.
    def refresh
      fetched = { "fetched_at" => Time.current.iso8601, "tabs" => @source.tabs(sheet_key, TABS) }
      @cache.write(cache_key, fetched, expires_in: KEEP_FOR)
      fetched
    rescue SheetSource::Error => e
      Rails.error.report(e, handled: true, severity: :warning, context: { design_day_sheet: sheet_key })
      nil
    end
  end
end
