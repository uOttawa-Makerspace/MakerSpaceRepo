# frozen_string_literal: true

require "prism"

# Whether a job's spec file really runs "a job that is safe to run twice" for that job: the call sits in the job's
# own `RSpec.describe`, directly or in groups under it, and neither it nor a group around it is skipped. Text that
# only mentions the example (a comment, a string, another job's group, a shared group nobody includes) does not count.
# Used by spec/config/jobs_run_twice_spec.rb.
module RunTwiceExampleScan
  EXAMPLE = "a job that is safe to run twice"
  INCLUDES = %i[it_behaves_like include_examples it_should_behave_like].freeze
  # Blocks that run their body as part of the group around them.
  GROUPS = %i[describe context each].freeze
  SKIPS = %i[skip pending].freeze

  module_function

  def covered?(source, job)
    statements(Prism.parse(source).value.statements).any? do |node|
      describe_of?(node, job) && group_covered?(node)
    end
  end

  def describe_of?(node, job)
    call?(node) && node.name == :describe && node.receiver&.slice == "RSpec" && first_argument(node)&.slice == job
  end

  def first_argument(node) = Array(node.arguments&.arguments).first

  def group_covered?(group)
    return false if skipped?(group)

    body = block_statements(group)
    body.none? { |node| skips?(node) } && body.any? { |node| example?(node) || covered_group?(node) }
  end

  def covered_group?(node) = call?(node) && GROUPS.include?(node.name) && group_covered?(node)

  def example?(node)
    return false unless call?(node) && INCLUDES.include?(node.name) && !skipped?(node)

    name = first_argument(node)
    name.is_a?(Prism::StringNode) && name.unescaped == EXAMPLE && block_statements(node).none? { |inner| skips?(inner) }
  end

  # :skip, skip: or pending: among the arguments.
  def skipped?(node)
    Array(node.arguments&.arguments).any? do |argument|
      case argument
      when Prism::SymbolNode then SKIPS.include?(argument.unescaped.to_sym)
      when Prism::KeywordHashNode then skip_key?(argument)
      else false
      end
    end
  end

  def skip_key?(hash)
    hash.elements.any? do |pair|
      pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) && SKIPS.include?(pair.key.unescaped.to_sym) &&
        !pair.value.is_a?(Prism::FalseNode)
    end
  end

  # A `skip` in the group itself or in one of its before hooks skips every example of the group.
  def skips?(node)
    return false unless call?(node)
    return true if SKIPS.include?(node.name)

    node.name == :before && block_statements(node).any? { |inner| call?(inner) && SKIPS.include?(inner.name) }
  end

  def call?(node) = node.is_a?(Prism::CallNode)

  def block_statements(node) = statements(node.block&.body)

  def statements(node) = node.is_a?(Prism::StatementsNode) ? node.body : []
end
