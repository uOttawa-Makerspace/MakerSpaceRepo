# frozen_string_literal: true

module FormCrawl
  # What a person would send: the page's values, with each empty field filled in.
  class Values
    def initialize(form, world)
      @form = form
      @world = world
    end

    def pairs(button)
      pairs = @form.pairs { |control| plausible(control) }
      pairs = with_files(pairs)
      pairs << [button["name"], button["value"].to_s] if button && button["name"].present?
      pairs
    end

    def self.encode(pairs)
      URI.encode_www_form(pairs.map { |name, value| [name, value.is_a?(Rack::Test::UploadedFile) ? "a file" : value] })
    end

    # The body and its content type; with a file, the parameters as Rails builds them.
    def self.body(pairs)
      uploads = pairs.map(&:last).grep(Rack::Test::UploadedFile)
      return [encode(pairs), "application/x-www-form-urlencoded"] if uploads.empty?

      stand_ins = pairs.map.with_index do |(name, value), index|
        [name, uploads.include?(value) ? "upload #{index}" : value]
      end
      files = stand_ins.zip(pairs).to_h { |(_, stand_in), (_, value)| [stand_in, value] }
      [restore(Rack::Utils.parse_nested_query(URI.encode_www_form(stand_ins)), files), nil]
    end

    def self.restore(value, files)
      case value
      when Hash then value.transform_values { |inner| restore(inner, files) }
      when Array then value.map { |inner| restore(inner, files) }
      else files.fetch(value, value)
      end
    end

    private

    # A file field the page uploads by script sends no file with the form.
    def with_files(pairs)
      names = file_inputs.map { |input| input["name"] }
      sent = file_inputs.reject { |input| input["data-file-upload-helper"] }
      others = pairs.reject { |name, _| names.include?(name) }
      others + sent.map { |input| [input["name"], upload(input["name"])] }
    end

    def file_inputs
      @form.controls.select { |control| control["type"] == "file" && control["name"] }
    end

    def upload(name)
      picture = name.match?(/image|photo|avatar/)
      file, type = picture ? ["avatar.png", "image/png"] : ["RepoFile1.pdf", "application/pdf"]
      Rack::Test::UploadedFile.new(Rails.root.join("spec/support/assets", file), type)
    end

    BY_TYPE = {
      "email" => "formcrawl@uottawa.ca",
      "date" => "2026-07-20",
      "datetime-local" => "2026-07-20T10:00",
      "time" => "10:00",
      "month" => "2026-07",
      "tel" => "613-555-0100",
      "url" => "https://example.com/x",
      "color" => "#336699"
    }.freeze

    def plausible(control)
      type = control["type"].to_s
      return control["min"].presence || "1" if %w[number range].include?(type)
      return PageCrawl::PASSWORD if type == "password"

      BY_TYPE[type] || by_name(control["name"].to_s)
    end

    def by_name(name)
      case name
      when /username/ then @world.records[:target_username]
      when /email/ then BY_TYPE["email"]
      when /date|_at\]|start|end_/ then BY_TYPE["date"]
      else "Crawl text value"
      end
    end
  end
end
