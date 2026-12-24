# frozen_string_literal: true

module FormCrawl
  # Which of a request's parameters the server used: the ones a permit call let through, the ones
  # code outside the views read, and the ones a permit call dropped. Recording is off, and
  # ActionController::Parameters behaves as always, outside a `record` block.
  module Reads
    Result = Struct.new(:read, :kept, :taken_whole, :dropped) do
      # Was the parameter at `path` (["training", "name"]) used?
      def used?(path)
        read.include?(path) || (1..path.size).any? { |size| taken_whole.include?(path.first(size)) } ||
          kept.any? { |kept_path| kept_path.first(path.size) == path }
      end

      # Did a permit call leave the parameter out?
      def dropped?(path) = dropped.include?(path.last)
    end

    class << self
      attr_accessor :current

      def record(&)
        install
        result = self.current = Result.new(Set.new, Set.new, Set.new, Set.new)
        # Not through `current`: a permit call reports what it dropped while recording is paused.
        dropped = ->(*, payload) { result.dropped.merge(payload[:keys].map(&:to_s)) }
        ActiveSupport::Notifications.subscribed(dropped, "unpermitted_parameters.action_controller", &)
        result
      ensure
        self.current = nil
      end

      def install
        ActionController::Parameters.prepend(Tracker) unless ActionController::Parameters <= Tracker
      end

      # The names of everything inside `value`, as paths. List positions are not part of a path.
      def paths(value, at = [])
        value = value.instance_variable_get(:@parameters) if value.is_a?(ActionController::Parameters)
        case value
        when Hash then value.empty? ? [at] : value.flat_map { |key, inner| paths(inner, at + [key.to_s]) }
        when Array then list_paths(value, at)
        else [at]
        end.uniq
      end

      # A read by the application's own code, not by a view that only writes the value back.
      def read(path)
        app = Rails.root.join("app/").to_s
        from = caller_locations(2, 60).find { |location| location.path.start_with?(app) }
        current.read << path unless from && from.path.delete_prefix(app).start_with?("views", "helpers", "components")
      end

      private

      def list_paths(list, at)
        nested = list.select { |item| item.is_a?(Hash) || item.is_a?(ActionController::Parameters) }
        nested.empty? ? [at] : nested.flat_map { |item| paths(item, at) }
      end
    end

    # Each nested set of parameters remembers its path, so a read of params[:a][:b] is one of a.b.
    module Tracker
      def crawl_path = @crawl_path || []

      %i[\[\] fetch require delete].each do |name|
        define_method(name) do |key, *args, &block|
          return super(key, *args, &block) unless Reads.current

          Array(key).each { |one| Reads.read(crawl_path + [one.to_s]) }
          tag(super(key, *args, &block), crawl_path + [key.to_s])
        end
      end

      def dig(*keys)
        (1..keys.size).each { |size| Reads.read(crawl_path + keys.first(size).map(&:to_s)) } if Reads.current
        super
      end

      %i[key? has_key? include? member?].each do |name|
        define_method(name) do |key|
          Reads.read(crawl_path + [key.to_s]) if Reads.current
          super(key)
        end
      end

      def values_at(*keys)
        keys.each { |key| Reads.current&.taken_whole&.add(crawl_path + [key.to_s]) }
        super
      end

      # Reading all of an unfiltered set uses every field in it. A permitted set uses only what the
      # permit call kept.
      %i[permit! to_unsafe_h to_h each each_pair each_value each_key keys values].each do |name|
        define_method(name) do |*args, &block|
          Reads.current&.taken_whole&.add(crawl_path) unless permitted?
          super(*args, &block)
        end
      end

      def permit_filters(filters, **options)
        recording = Reads.current
        return super unless recording

        # `expect` asks for no report of what it leaves out; ask for one while recording.
        result = unrecorded { super(filters, **options, on_unpermitted: :log) }
        Reads.paths(result).each { |path| recording.kept << (crawl_path + path) } unless result.empty?
        tag(result, crawl_path)
      end

      %i[slice except extract! merge compact select reject].each do |name|
        define_method(name) do |*args, &block|
          tag(super(*args, &block), crawl_path)
        end
      end

      private

      def unrecorded
        recording = Reads.current
        Reads.current = nil
        yield
      ensure
        Reads.current = recording
      end

      def tag(value, path)
        case value
        when ActionController::Parameters then value.instance_variable_set(:@crawl_path, path)
        when Array then value.each { |item| tag(item, path) }
        end
        value
      end
    end
  end
end
