# frozen_string_literal: true

# The offences a linter already reports on old code, kept in a file so CI fails only on new ones. Each line of the
# file is "count<TAB>fingerprint"; the count of a fingerprint may fall but never rise. Used by bin/erb-lint and
# bin/ruby-lint, which run without Rails.
class LintBaseline
  # `name` is the command (messages name it), `path` the baseline file, `current` a hash of fingerprint => count.
  def initialize(name:, path:, current:)
    @name = name
    @path = path
    @current = current
  end

  # Runs the command: --update rewrites the file, anything else checks against it. Returns the exit status.
  def run(argv, out: $stdout, err: $stderr)
    argv.include?("--update") ? update(out) : check(out, err)
  end

  private

  def update(out)
    File.write(@path, @current.sort.map { |fingerprint, count| "#{count}\t#{fingerprint}\n" }.join)
    out.puts "#{@name}: baseline written, #{@current.values.sum} in #{@current.size} fingerprints"
    0
  end

  def check(out, err)
    return report_added(err) if added.any?

    fewer = known.sum { |fingerprint, count| [count - @current.fetch(fingerprint, 0), 0].max }
    note = fewer.positive? ? ", #{fewer} fewer than the baseline: run bin/#{@name} --update" : ""
    out.puts "#{@name}: no new offenses (#{@current.values.sum} baselined#{note})"
    0
  end

  def report_added(err)
    err.puts "#{@name}: new offenses (more than in #{File.basename(@path)}):"
    added.each { |fingerprint, count| err.puts "  #{known[fingerprint]} -> #{count}  #{fingerprint.gsub("\t", '  ')}" }
    1
  end

  def added
    @added ||= @current.select { |fingerprint, count| count > known[fingerprint] }.sort
  end

  def known
    @known ||= File.foreach(@path).with_object(Hash.new(0)) do |line, counts|
      count, fingerprint = line.chomp.split("\t", 2)
      counts[fingerprint] = count.to_i if fingerprint
    end
  end
end
