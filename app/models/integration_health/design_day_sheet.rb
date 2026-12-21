# frozen_string_literal: true

module IntegrationHealth
  # Design Day sheet: the Google Sheets API key and the current design day's sheet are set, and the cached copy
  # (DesignDay::Sheet) has been fetched. The copy is fetched only when the Design Day app asks for data and is kept a
  # day, so a missing copy may only mean nobody opened the app.
  #
  # Not configured: no API key (DesignDay::SheetSource.configured?) or no sheet saved on the design day.
  # Amber: no cached copy (nobody opened the Design Day app for a day, or Google could not be read).
  class DesignDaySheet
    include Check

    REASONS = %i[api_key_missing sheet_missing no_copy copied].freeze

    def initialize(sheet: DesignDay::Sheet.current, api_key: DesignDay::SheetSource.configured?)
      @sheet = sheet
      @api_key = api_key
    end

    def i18n_key = :design_day_sheet

    def status
      return IntegrationHealth.off(:api_key_missing) unless @api_key
      return IntegrationHealth.off(:sheet_missing) unless @sheet.configured?
      return IntegrationHealth.warning(:no_copy) unless @sheet.cached_at

      IntegrationHealth.ok(:copied)
    end

    def facts
      { api_key: @api_key, sheet: @sheet.configured?, copy_fetched: @sheet.cached_at }
    end
  end
end
