# frozen_string_literal: true

require "prism"

# Reads Ruby files with Prism (no regexes) and reports, per method (or rake task block):
#  - the `deliver_now` calls it makes, and
#  - the most persisting writes any one path through its body makes outside a transaction or lock.
# Used by spec/config/atomic_writes_spec.rb.
module AtomicWritesScan
  WRITES = %i[
    save save! update update! create create! destroy destroy! delete increment! decrement!
    insert insert! upsert
    update_column update_columns update_all delete_all insert_all insert_all! upsert_all toggle! touch
    destroy_all update_attribute update_attribute! find_or_create_by find_or_create_by! create_or_find_by
    create_or_find_by! first_or_create first_or_create! update_counters increment_counter decrement_counter
    attach purge destroy_by delete_by touch_all
  ].to_set.freeze
  # `<<` on an association writes, but the scan cannot tell it from `<<` on an array or a string: not counted.
  # `insert` on an array, a string or an outside service is counted, for the same reason.
  # send(:save) and friends count by the literal symbol.
  SENDS = %i[send public_send __send__].to_set.freeze
  # A block passed to one of these runs under a transaction or a row lock.
  PROTECTED_BLOCKS = %i[
    transaction with_lock own_transaction locked_operation serialising_account_deletion
    with_fold_lock
  ].to_set.freeze
  # A write in the body of one of these runs once per item: it counts as two. A transaction opened inside the body
  # (one per item) protects its writes, so a loop of per-item transactions is not flagged.
  LOOPS = %i[each each_with_index each_with_object map collect flat_map find_each find_in_batches in_batches times
             each_slice each_cons each_key each_value each_pair filter_map select reject filter reduce inject loop
             upto downto step].to_set.freeze
  # Receivers that are not records: file system, cache, hashes and the like.
  NOT_RECORDS = %w[File FileUtils Dir Rails ENV Tempfile Rack Blob].to_set.freeze

  # name is qualified: Order#refund! (instance), Order.refund! (class method), `task ns:name` (rake).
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

  # Every def, define_method block and rake `task ... do` block, each measured on its own body. scope is the
  # enclosing constant path and rake namespaces; singleton is true inside `class << self`.
  def collect(node, file, found, scope = [], singleton: false)
    return found unless node.is_a?(Prism::Node)

    name = unit_name(node, scope, singleton)
    found << measure(node, file, name) if name
    inner, inner_singleton = enter(node, scope, singleton)
    node.compact_child_nodes.each { |child| collect(child, file, found, inner, singleton: inner_singleton) }
    found
  end

  def enter(node, scope, singleton)
    case node
    when Prism::ClassNode, Prism::ModuleNode then [scope + [node.constant_path.slice], false]
    when Prism::SingletonClassNode then [scope, true]
    when Prism::CallNode then [rake_namespace?(node) ? scope + [namespace_name(node)] : scope, singleton]
    else [scope, singleton]
    end
  end

  def rake_namespace?(node) = node.name == :namespace && node.block.is_a?(Prism::BlockNode)

  def namespace_name(node) = literal_name(node.arguments&.arguments&.first)

  def unit_name(node, scope, singleton)
    case node
    when Prism::DefNode then qualified(node.name.to_s, scope, singleton || node.receiver.is_a?(Prism::SelfNode))
    when Prism::CallNode then call_unit_name(node, scope, singleton)
    end
  end

  def call_unit_name(node, scope, singleton)
    return nil unless node.block.is_a?(Prism::BlockNode)
    return "task #{(scope_namespaces(scope) + [task_name(node)]).join(":")}" if node.name == :task
    return nil unless node.name == :define_method

    qualified(literal_name(node.arguments&.arguments&.first), scope, singleton)
  end

  # Rake namespaces are kept apart from constants by the scope entries' shape: a constant path starts uppercase.
  def scope_namespaces(scope) = scope.grep_v(/\A[A-Z]/)

  def qualified(name, scope, singleton)
    constants = scope.grep(/\A[A-Z]/)
    "#{constants.join("::")}#{singleton ? "." : "#"}#{name}"
  end

  # `task :send_emails, [...]` names the task by its symbol, `task remind: :environment` by its first key.
  def task_name(node)
    first = node.arguments&.arguments&.first
    first = first.elements.first.key if first.is_a?(Prism::KeywordHashNode)
    literal_name(first)
  end

  def literal_name(node) = node.respond_to?(:unescaped) ? node.unescaped : node&.slice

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
    node.is_a?(Prism::DefNode) || unit_name(node, [], false)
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

    return looped_call_writes(node) if LOOPS.include?(node.name) && node.block

    (write?(node) ? 1 : 0) + children_writes(node)
  end

  # `records.each { ... }` counts the body's writes; `records.each(&:save!)` is a looped write of its own.
  def looped_call_writes(node)
    inside = node.block.is_a?(Prism::BlockNode) ? path_writes(node.block) : block_pass_writes(node.block)
    path_writes(node.receiver) + path_writes(node.arguments) + looped(inside)
  end

  def block_pass_writes(block)
    symbol = block.expression
    symbol.is_a?(Prism::SymbolNode) && WRITES.include?(symbol.unescaped.to_sym) ? 1 : 0
  end

  def looped(writes) = writes.zero? ? 0 : [writes, 2].max

  def children_writes(node)
    node.compact_child_nodes.sum { |child| path_writes(child) }
  end

  def protected_call?(node)
    node.block.is_a?(Prism::BlockNode) && PROTECTED_BLOCKS.include?(node.name)
  end

  def write?(node)
    name = written_name(node)
    return false unless WRITES.include?(name)
    return false if not_a_record?(node.receiver)

    # Model.delete(id) deletes a row; hash.delete(:key) does not.
    name != :delete || !node.arguments || constant?(node.receiver)
  end

  def written_name(node)
    first = node.arguments&.arguments&.first
    SENDS.include?(node.name) && first.is_a?(Prism::SymbolNode) ? first.unescaped.to_sym : node.name
  end

  def constant?(node) = node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)

  def not_a_record?(receiver) = constant?(receiver) && NOT_RECORDS.include?(receiver.slice)
end
