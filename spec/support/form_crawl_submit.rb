# frozen_string_literal: true

module FormCrawl
  # One form sent: what the server answered and which of the sent fields it used.
  class Submit
    # Rails' own fields.
    RAILS_FIELDS = %w[utf8 _method authenticity_token commit button].freeze

    def initialize(session, world, target, referer)
      @session = session
      @world = world
      @target = target
      @referer = referer
      @method, @key, @path = target.action
    end

    # Yields [kind, action, field, page, detail] for each thing wrong.
    def call(&report)
      pairs = Values.new(@target.form, @world).pairs(@target.button)
      reads = Reads.record { deliver(pairs) }
      report_status(&report)
      report_unused(pairs, reads, &report)
    rescue StandardError, NotImplementedError => e
      yield :error, label, nil, @target.page, "#{e.class}: #{e.message.lines.first}"
    end

    private

    def label = "#{@method.upcase} #{@key}"

    # A browser posts every form that is not a GET, and Rails reads _method from the body.
    def deliver(pairs)
      return get_form(pairs) if @method == "get"

      verb = pairs.any? { |name, _| name == "_method" } ? :post : @method.to_sym
      params, type = Values.body(pairs)
      headers = stream_headers.merge(type ? { "CONTENT_TYPE" => type } : {})
      @session.process(verb, @path, params: params, headers: headers, xhr: script?)
    end

    def get_form(pairs)
      address = "#{@path[/\A[^?]*/]}?#{Values.encode(pairs)}"
      @session.get(address, headers: { "HTTP_REFERER" => @referer }, xhr: script?)
    end

    # The headers of a form post, asking for Turbo streams unless the form opted out.
    def stream_headers
      headers = { "HTTP_REFERER" => @referer }
      headers["Accept"] = "text/vnd.turbo-stream.html, text/html" if @target.form.node["data-turbo"] != "false"
      headers
    end

    def script? = @target.form.node["data-remote"] == "true"

    def report_status
      status = @session.response.status
      yield :error, label, nil, @target.page, "answered #{status}" if status >= 500
    end

    def report_unused(pairs, reads)
      sent = Reads.paths(Rack::Utils.parse_nested_query(Values.encode(pairs)))
      sent.reject { |path| path.empty? || used?(path, reads) }.each do |path|
        yield :unused, label, path.join("."), @target.page, nil
      end
    end

    def used?(path, reads)
      return true if RAILS_FIELDS.include?(path.join(".")) || reads.used?(path)

      !reads.dropped?(path) && Source.names?(@key, path.last)
    end
  end
end
