# frozen_string_literal: true

require "rails_helper"
require "open3"

# bin/ruby-lint in a checkout that lies inside another one, as a worktree does: the outer checkout's configuration
# excludes the folder the inner one is in, which must not leave the inner one without a file to inspect.
RSpec.describe "bin/ruby-lint in a checkout inside another one" do
  around do |example|
    Dir.mktmpdir do |outer|
      @inner = File.join(outer, "worktrees", "inner")
      # RuboCop takes the folder of the highest Gemfile for the project, and reads no configuration above it.
      write(outer, "Gemfile", "")
      write(outer, ".rubocop.yml", "AllCops:\n  Exclude:\n    - \"worktrees/**/*\"\n")
      lay_out_inner_checkout
      example.run
    end
  end

  def write(folder, path, content)
    file = File.join(folder, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, content)
  end

  def lay_out_inner_checkout
    %w[bin/ruby-lint lib/lint_baseline.rb lib/rubocop_offense_counts.rb].each do |path|
      write(@inner, path, Rails.root.join(path).read)
    end
    write(@inner, ".rubocop.yml", "AllCops:\n  DisabledByDefault: true\n")
    write(@inner, "config/ruby-lint-baseline.txt", "")
    write(@inner, "plain.rb", "# frozen_string_literal: true\n")
  end

  it "inspects its own files" do
    # RUBOCOP_OPTS unset: the devcontainer's worktree environment sets the option there.
    out, err, status = Open3.capture3({ "RUBOCOP_OPTS" => nil }, RbConfig.ruby, "bin/ruby-lint", chdir: @inner)

    expect(err).to eq("")
    expect(out).to eq("ruby-lint: no new offenses (0 baselined)\n")
    expect(status).to be_success
  end
end
