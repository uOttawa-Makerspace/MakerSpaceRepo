# frozen_string_literal: true

module Api
  module V1
    # Explicit allowlist: no id, is_live or timestamps. Floorplan lists are always arrays, in the same order.
    module DesignDaySerializer
      module_function

      def call(design_day)
        {
          year: design_day.year,
          semester: design_day.semester,
          day: design_day.day,
          sheet_key: design_day.sheet_key,
          show_floorplans: design_day.show_floorplans,
          show_floorplans_day2: design_day.show_floorplans_day2,
          **floorplan_lists(design_day)
        }
      end

      def floorplan_lists(design_day)
        floorplans = design_day.floorplans.attached? ? design_day.floorplans.to_a : []
        {
          floorplan_urls: floorplans.map(&:url),
          floorplan_titles: floorplans.map { |f| f.metadata[:floorplan_title] },
          floorplan_days: design_day.floorplan_days || [],
          floorplan_preview_urls: floorplans.map { |f| preview_url(f) }
        }
      end

      # The downsized copy of a floorplan, through the app's storage proxy: the URL does not expire and the
      # answer may be cached by browsers and the CDN. A file that is not resized is its own preview.
      def preview_url(floorplan)
        Rails.application.routes.url_helpers.rails_storage_proxy_url(
          ImageVariants.at_size(floorplan, :preview), **ActiveStorage::Current.url_options
        )
      end
    end
  end
end
