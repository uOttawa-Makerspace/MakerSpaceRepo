# frozen_string_literal: true

module FormCrawl
  # The controller's own code, with its concerns and parents: a parameter it names may be read only
  # on a path this submit did not take.
  module Source
    @texts = {}

    def self.names?(key, name)
      controller = "#{key.split('#').first.camelize}Controller".safe_constantize
      return false unless controller

      @texts[controller] ||= files(controller).map { |file| File.read(file) }.join
      @texts[controller].match?(/\b#{Regexp.escape(name)}\b/)
    end

    def self.files(controller)
      app = Rails.root.join("app/controllers/").to_s
      controller.ancestors.filter_map do |ancestor|
        next if ancestor == ApplicationController || !ancestor.name

        file = Object.const_source_location(ancestor.name)&.first
        file if file&.start_with?(app)
      end
    end
  end
end
