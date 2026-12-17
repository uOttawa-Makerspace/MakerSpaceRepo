# frozen_string_literal: true

require "prism"

# Reads Ruby files with Prism (no regexes) and reports, per method (or rake task block):
#  - the `deliver_now` calls it makes, and
#  - the most persisting writes any one path through its body makes outside a transaction or lock.
# Used by spec/config/atomic_writes_spec.rb.
module AtomicWritesScan
  WRITES = %i[
    save save! update update! create create! destroy destroy! delete increment! decrement!
    update_column update_columns update_all delete_all insert_all insert_all! upsert_all toggle! touch
  ].to_set.freeze
  # A block passed to one of these runs under a transaction or a row lock.
  PROTECTED_BLOCKS = %i[
    transaction with_lock own_transaction locked_operation serialising_account_deletion
    with_fold_lock
  ].to_set.freeze
  # A write in the body of one of these runs once per item: it counts as two. A transaction opened inside the body
  # (one per item) protects its writes, so a loop of per-item transactions is not flagged.
  LOOPS = %i[each each_with_index each_with_object map flat_map find_each find_in_batches in_batches times
             each_slice each_key each_pair filter_map].to_set.freeze
  # Receivers that are not records: file system, cache, hashes and the like.
  NOT_RECORDS = %w[File FileUtils Dir Rails ENV Tempfile Rack Blob].to_set.freeze

  Unit = Struct.new(:file, :name, :writes, :deliver_now)

  module_function

  def units(root)
    Dir[File.join(root, "{app,lib}/**/*.{rb,rake}")].sort.flat_map do |path|
      units_in(File.read(path), path.delete_prefix("#{root}/"))
    end
  end

  def units_in(source, file)
    collect(Prism.parse(source).value, file, [])
  end

  # Entries found in the code against entries in the allowlist, both as "file#method" keys:
  # unlisted = found but not allowed (a new gap), stale = allowed but no longer found.
  def compare(found, allowed)
    {
      unlisted: found.uniq - allowed,
      stale: allowed - found.uniq,
      repeated: allowed.tally.select { |_, n| n > 1 }.keys
    }
  end

  # Every DefNode and every rake `task ... do` block, each measured on its own body.
  def collect(node, file, found)
    return found unless node.is_a?(Prism::Node)

    name = unit_name(node)
    found << measure(node, file, name) if name
    node.compact_child_nodes.each { |child| collect(child, file, found) }
    found
  end

  def unit_name(node)
    case node
    when Prism::DefNode then node.name.to_s
    when Prism::CallNode
      node.block.is_a?(Prism::BlockNode) && node.name == :task ? "task #{task_name(node)}" : nil
    end
  end

  # `task :send_emails, [...]` names the task by its symbol, `task remind: :environment` by its first key.
  def task_name(node)
    first = node.arguments&.arguments&.first
    first = first.elements.first.key if first.is_a?(Prism::KeywordHashNode)
    first.respond_to?(:unescaped) ? first.unescaped : first&.slice
  end

  def measure(node, file, name)
    body = node.is_a?(Prism::DefNode) ? node.body : node.block.body
    Unit.new(file, name, path_writes(body), deliver_now_calls(body))
  end

  def deliver_now_calls(node)
    return 0 unless node.is_a?(Prism::Node)

    own = node.is_a?(Prism::CallNode) && node.name == :deliver_now ? 1 : 0
    own + node.compact_child_nodes.sum { |child| nested_unit?(child) ? 0 : deliver_now_calls(child) }
  end

  def nested_unit?(node)
    node.is_a?(Prism::DefNode) || unit_name(node)
  end

  # The most writes on one straight path: branches of an if/unless/case/rescue count as alternatives.
  def path_writes(node)
    case node
    when nil then 0
    when Prism::DefNode then 0
    when Prism::StatementsNode then sequence_writes(node.body)
    when Prism::IfNode then branch(node.predicate, node.statements, node.subsequent)
    when Prism::UnlessNode then branch(node.predicate, node.statements, node.else_clause)
    when Prism::CaseNode, Prism::CaseMatchNode then branch(node.predicate, *node.conditions, node.else_clause)
    when Prism::BeginNode then begin_writes(node)
    when Prism::CallNode then call_writes(node)
    when Prism::WhileNode, Prism::UntilNode, Prism::ForNode then looped(children_writes(node))
    else children_writes(node)
    end
  end

  # Statements run in order, except that `return if x` style guards end the path: the writes in a branch that
  # returns are an alternative to the statements after it, not added to them.
  def sequence_writes(statements)
    first, *rest = statements
    return 0 unless first

    after = sequence_writes(rest)
    return path_writes(first) + after unless returning_guard?(first)

    path_writes(first.predicate) + [path_writes(first.statements), after].max
  end

  def returning_guard?(node)
    case node
    when Prism::IfNode then node.subsequent.nil? && ends_with_return?(node.statements)
    when Prism::UnlessNode then node.else_clause.nil? && ends_with_return?(node.statements)
    else false
    end
  end

  def ends_with_return?(statements) = statements&.body&.last.is_a?(Prism::ReturnNode)

  def branch(common, *alternatives)
    path_writes(common) + alternatives.map { |a| path_writes(a) }.max
  end

  def begin_writes(node)
    rescues = []
    rescue_node = node.rescue_clause
    while rescue_node
      rescues << rescue_node
      rescue_node = rescue_node.subsequent
    end
    path_writes(node.statements) + (rescues.map { |r| path_writes(r.statements) }.max || 0) +
      path_writes(node.else_clause) + path_writes(node.ensure_clause)
  end

  def call_writes(node)
    return path_writes(node.receiver) + path_writes(node.arguments) if protected_call?(node)

    return path_writes(node.receiver) + path_writes(node.arguments) + looped(path_writes(node.block)) if loop?(node)

    (write?(node) ? 1 : 0) + children_writes(node)
  end

  def loop?(node) = node.block.is_a?(Prism::BlockNode) && LOOPS.include?(node.name)

  def looped(writes) = writes.zero? ? 0 : [writes, 2].max

  def children_writes(node)
    node.compact_child_nodes.sum { |child| path_writes(child) }
  end

  def protected_call?(node)
    node.block.is_a?(Prism::BlockNode) && PROTECTED_BLOCKS.include?(node.name)
  end

  def write?(node)
    return false unless WRITES.include?(node.name)
    return false if node.receiver.is_a?(Prism::ConstantReadNode) && NOT_RECORDS.include?(node.receiver.name.to_s)
    return false if node.name == :delete && node.arguments

    true
  end
end
