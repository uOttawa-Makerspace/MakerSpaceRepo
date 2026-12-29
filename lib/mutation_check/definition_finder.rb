# frozen_string_literal: true

require "prism"

module MutationCheck
  # Walks a Ruby syntax tree and lists its method definitions for ChangedMethods.
  class DefinitionFinder < Prism::Visitor
    attr_reader :definitions

    def initialize(path)
      @path = path
      @definitions = []
      @namespace = []
      @singleton = false
      @in_block = false
      super()
    end

    def visit_class_node(node)
      within_namespace(node) { super }
    end

    def visit_module_node(node)
      within_namespace(node) { super }
    end

    def visit_singleton_class_node(node)
      outer = @singleton
      @singleton = true
      super
      @singleton = outer
    end

    def visit_block_node(node)
      within_block { super }
    end

    def visit_lambda_node(node)
      within_block { super }
    end

    def visit_def_node(node)
      @definitions << ChangedMethods::Definition.new(
        subject: "#{@namespace.join('::')}#{symbol(node)}#{node.name}",
        path: @path,
        lines: node.location.start_line..last_line(node),
        mutable: mutable?(node)
      )
      super
    end

    private

    def within_namespace(node)
      @namespace.push(node.constant_path.slice.delete_prefix("::"))
      yield
      @namespace.pop
    end

    def within_block
      outer = @in_block
      @in_block = true
      yield
      @in_block = outer
    end

    # The line the node's text ends on. An endless method's own location stops before the text of a heredoc in it.
    def last_line(node)
      closing = node.closing_loc if node.respond_to?(:closing_loc)
      own = [ node.location.end_line, closing&.start_line ].compact
      (own + node.compact_child_nodes.map { |child| last_line(child) }).max
    end

    def symbol(node)
      node.receiver || @singleton ? "." : "#"
    end

    def mutable?(node)
      return false if @in_block || @namespace.empty?

      node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
    end
  end
end
