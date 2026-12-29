# frozen_string_literal: true

require "spec_helper"
require "json"
require "open3"
require "yaml"

# Checks the committed instructions for people and AI agents (no Rails, no database):
# - every repository path they name in backticks exists, so a moved or renamed file is caught;
# - nothing private or personal is tracked (doc/flows/, doc/refactor/, *.local.md, .claude/settings.local.json);
# - the root CLAUDE.md loads AGENTS.md and AGENTS.local.md, and every nested CLAUDE.md is exactly `@AGENTS.md`;
# - every reviewer agent and skill has the frontmatter Claude Code needs, and the agents are read-only;
# - .claude/settings.json holds only deny rules, and they deny and allow the commands in the tables below.
#
# A path reference is a backticked span (outside fenced code blocks), with any `:line` or `:line-line` suffix
# removed, that is either:
# - a path: a slash and nothing but letters, digits, `_`, `-`, `.` and slashes (so no spaces, `*`, `<x>`), starting
#   with one of ROOTS, the repository's top-level folders (so `refs/heads/staging` or `/api/v1` are not paths); or
# - a bare root file name: ROOT_FILES or a name ending in one of ROOT_FILE_EXTENSIONS (`Gemfile.lock`, `AGENTS.md`).
# Spans under the git-ignored private folders and `.local.` files are skipped: a clean checkout does not have them.
#
# The deny rules are read with a small model of the matching rules documented for Claude Code permissions
# (code.claude.com/docs/en/permissions): `*` matches any text; a trailing ` *` that is the only wildcard also
# matches the bare command; a command is split on `&&`, `||`, `;`, `|`, `&` and newlines outside quotes and a deny
# rule applies to any part; a deny rule also matches a part after its leading variable assignments and the
# wrappers `timeout`, `time`, `nice`, `nohup` are stripped. The model is ours, not Claude Code's matcher.
module AgentInstructions
  ROOT = File.expand_path("../..", __dir__)
  ROOTS = %w[.claude .github app bin config db doc lib public scripts spec].freeze
  ROOT_FILES = %w[Gemfile Dockerfile Rakefile Procfile].freeze
  ROOT_FILE_EXTENSIONS = %w[.md .yml .yaml .json .lock .rb .js .ts].freeze
  NESTED_DIRS = "{app,bin,config,db,doc,lib,public,scripts,spec}"
  PRIVATE = %r{\Adoc/(?:flows|refactor)(?:/|\z)}
  PATH_SHAPE = %r{\A[\w.-]+(?:/[\w.-]+)+/?\z}
  FILE_NAME_SHAPE = /\A[\w.-]+\z/
  LINE_SUFFIX = /:\d+(?:-\d+)?\z/
  FENCED_BLOCK = /^\s*```.*?^\s*```/m
  BACKTICKED = /`([^`\n]+)`/
  READ_ONLY_TOOLS = %w[Read Grep Glob].freeze
  REVIEWER_MODELS = { "code-reviewer" => "opus", "security-reviewer" => "opus", "style-reviewer" => "sonnet" }.freeze
  NESTED_CLAUDE = "@AGENTS.md\n"
  ROOT_CLAUDE = "@AGENTS.md\n@AGENTS.local.md\n"
  SHELL_TOKEN = /'[^']*'|"(?:\\.|[^"\\])*"|&&|\|\||\|&|[;|&\n]|[^'"&|;\n]+|['"]/
  SEPARATOR = /\A(?:&&|\|\||\|&|[;|&\n])\z/
  LEADING_PREFIXES = /\A(?:(?:\w+=\S*|timeout \S+|time|nice|nohup)\s+)+/

  def self.reference(span)
    candidate = span.sub(LINE_SUFFIX, "")
    candidate if (repo_path?(candidate) || root_file?(candidate)) && public_path?(candidate)
  end

  def self.repo_path?(span) = span.match?(PATH_SHAPE) && ROOTS.include?(span.split("/").first)

  def self.root_file?(span)
    span.match?(FILE_NAME_SHAPE) && (ROOT_FILES.include?(span) || ROOT_FILE_EXTENSIONS.include?(File.extname(span)))
  end

  def self.public_path?(span) = !span.match?(PRIVATE) && !span.include?(".local.")

  def self.path_references(text)
    text.gsub(FENCED_BLOCK, "").scan(BACKTICKED).flatten.filter_map { |span| reference(span) }.uniq
  end

  def self.private_tracked?(path)
    path.match?(PRIVATE) || path.end_with?(".local.md") || path == ".claude/settings.local.json"
  end

  def self.nested_agents_files = glob("#{NESTED_DIRS}/**/AGENTS.md").grep_v(PRIVATE)

  def self.nested_claude_files = glob("#{NESTED_DIRS}/**/CLAUDE.md").grep_v(PRIVATE)

  def self.agent_files = glob(".claude/agents/*.md")

  def self.skill_files = glob(".claude/skills/**/SKILL.md")

  def self.instruction_files
    %w[AGENTS.md CLAUDE.md] + glob("doc/agents/*.md") + nested_agents_files + agent_files + skill_files
  end

  def self.glob(pattern) = Dir.glob(pattern, base: ROOT).sort

  def self.read(path) = File.read(File.join(ROOT, path), encoding: "UTF-8")

  def self.missing_paths
    instruction_files.flat_map do |file|
      path_references(read(file)).reject { |path| File.exist?(File.join(ROOT, path)) }.map { |path| "#{file}: #{path}" }
    end
  end

  def self.tracked_files
    out, status = Open3.capture2("git", "ls-files", "-z", chdir: ROOT)
    raise "git ls-files failed" unless status.success?

    out.split("\0")
  end

  def self.frontmatter(path)
    match = read(path).match(/\A---\n(.*?)\n---\n/m)
    match ? YAML.safe_load(match[1]) : {}
  end

  def self.deny_rules = JSON.parse(read(".claude/settings.json")).dig("permissions", "deny")

  def self.denied?(command, rules = deny_rules)
    subcommands(command).any? do |part|
      [part, part.sub(LEADING_PREFIXES, "")].uniq.any? { |text| rules.any? { |rule| rule_matches?(rule, text) } }
    end
  end

  def self.subcommands(command)
    command.scan(SHELL_TOKEN).slice_when { |a, b| a.match?(SEPARATOR) || b.match?(SEPARATOR) }
      .map { |tokens| tokens.join.strip }.reject { |part| part.empty? || part.match?(SEPARATOR) }
  end

  def self.rule_matches?(rule, text)
    pattern = rule[/\ABash\((.*)\)\z/m, 1].sub(/:\*\z/, " *")
    regexp = Regexp.new("\\A#{pattern.split("*", -1).map { |part| Regexp.escape(part) }.join(".*")}\\z", Regexp::MULTILINE)
    text.match?(regexp) || (pattern.end_with?(" *") && pattern.count("*") == 1 && text == pattern.delete_suffix(" *"))
  end
end

RSpec.describe "Agent instructions" do
  describe "what counts as a path reference" do
    it "takes repository paths under a top-level folder, files and folders alike" do
      %w[app/models/pi_reader.rb doc/agents/ .claude/skills/verify-change/SKILL.md spec/javascript/].each do |span|
        expect(AgentInstructions.reference(span)).to eq(span)
      end
    end

    it "drops a line or line range suffix" do
      expect(AgentInstructions.reference("app/models/user.rb:12")).to eq("app/models/user.rb")
      expect(AgentInstructions.reference("app/models/user.rb:12-30")).to eq("app/models/user.rb")
    end

    it "takes bare file names, which must then be in the repository root" do
      %w[Gemfile.lock docker-compose.production.yml CLAUDE.md AGENTS.md Gemfile].each do |span|
        expect(AgentInstructions.reference(span)).to eq(span)
      end
    end

    it "skips commands, routes, globs, placeholders, branch names and words" do
      ["bundle info --path <gem>", "/api/v1", "/rfid/card_number", "app/views/**/*.erb", "spec/<x>",
       "refs/heads/staging", "fix/<description>", "git push origin staging", "staging", "vite_ruby", "*.rb"]
        .each { |span| expect(AgentInstructions.reference(span)).to be_nil, span }
    end

    it "skips the private folders and local files, which a clean checkout does not have" do
      %w[doc/flows/ doc/flows/README.md doc/refactor .claude/settings.local.json AGENTS.local.md].each do |span|
        expect(AgentInstructions.reference(span)).to be_nil, span
      end
    end

    it "reads backticked spans outside fenced code blocks only" do
      text = "See `app/models/user.rb` and `bin/rails c`.\n```sh\ncat `spec/fake/path.rb`\n```\n"

      expect(AgentInstructions.path_references(text)).to eq(["app/models/user.rb"])
    end
  end

  it "names only repository paths that exist" do
    expect(AgentInstructions.instruction_files.size).to be >= 10
    expect(AgentInstructions.missing_paths).to be_empty,
                                               "Paths named in agent instructions that do not exist:\n" \
                                               "#{AgentInstructions.missing_paths.join("\n")}"
  end

  describe "private and personal files" do
    it "recognises what must never be tracked" do
      %w[doc/flows/README.md doc/refactor/plan.md AGENTS.local.md app/x/CLAUDE.local.md .claude/settings.local.json]
        .each { |path| expect(AgentInstructions.private_tracked?(path)).to be(true), path }
      %w[doc/agents/specs.md .claude/settings.json CLAUDE.md doc/flows.md]
        .each { |path| expect(AgentInstructions.private_tracked?(path)).to be(false), path }
    end

    it "tracks none of them" do
      tracked = AgentInstructions.tracked_files

      expect(tracked).to include("AGENTS.md")
      expect(tracked.select { |path| AgentInstructions.private_tracked?(path) }).to be_empty
    end
  end

  describe "CLAUDE.md files" do
    it "loads AGENTS.md and the personal AGENTS.local.md at the root" do
      expect(AgentInstructions.read("CLAUDE.md")).to eq(AgentInstructions::ROOT_CLAUDE)
    end

    it "holds exactly @AGENTS.md in every nested folder, beside an AGENTS.md" do
      nested = AgentInstructions.nested_claude_files
      agents = AgentInstructions.nested_agents_files

      expect(agents).not_to be_empty
      expect(nested.map { |path| File.dirname(path) }).to match_array(agents.map { |path| File.dirname(path) })
      nested.each { |path| expect(AgentInstructions.read(path)).to eq(AgentInstructions::NESTED_CLAUDE), path }
    end
  end

  describe "frontmatter" do
    it "gives every reviewer agent its name, a description, read-only tools and its model" do
      expect(AgentInstructions.agent_files.map { |path| File.basename(path, ".md") })
        .to match_array(AgentInstructions::REVIEWER_MODELS.keys)
      AgentInstructions.agent_files.each do |path|
        meta = AgentInstructions.frontmatter(path)
        tools = meta["tools"].to_s.split(",").map(&:strip)

        expect(meta["name"]).to eq(File.basename(path, ".md")), path
        expect(meta["description"].to_s).not_to be_empty, path
        expect(meta["model"]).to eq(AgentInstructions::REVIEWER_MODELS.fetch(meta["name"])), path
        expect(tools).not_to be_empty, path
        expect(tools - AgentInstructions::READ_ONLY_TOOLS).to be_empty, "#{path} may only read and search"
      end
    end

    it "gives every skill the name of its folder and a description" do
      expect(AgentInstructions.skill_files).not_to be_empty
      AgentInstructions.skill_files.each do |path|
        meta = AgentInstructions.frontmatter(path)

        expect(meta["name"]).to eq(File.basename(File.dirname(path))), path
        expect(meta["description"].to_s).not_to be_empty, path
      end
    end
  end

  describe ".claude/settings.json" do
    # Commands the deny rules must refuse, read with the documented matching rules (see the top of this file).
    denied = [
      "git push origin staging", "git push -u origin master", "git push origin HEAD:staging",
      "git push origin wt/x:refs/heads/master", "git -C /rails push origin staging",
      "git -c push.default=current push origin HEAD:master", "timeout 30 git push origin staging",
      "git push --force origin fix/x", "git push origin fix/x --force-with-lease", "git push -f origin fix/x",
      "git -C . push -f origin fix/x", "git push origin +fix/x", "git -C . push origin +fix/x",
      "git push origin --delete fix/x", "git push -d origin fix/x", "git push origin :fix/x",
      "git -C . push origin --delete fix/x", "gh pr merge 2041 --squash",
      "RAILS_ENV=production bin/rails c", "cd /rails && RAILS_ENV=production bin/rails db:migrate",
      "echo ok; RACK_ENV=production bundle exec rackup", "export RAILS_ENV=production",
      "env RAILS_ENV=production bin/rails runner 'p 1'", "bin/rails db:migrate RAILS_ENV=production",
      "docker compose -f docker-compose.production.yml exec -e RAILS_ENV=production web bin/rails c",
      "docker run --env=RACK_ENV=production app",
      "docker exec app sh -c 'cd /rails && RAILS_ENV=production bin/rails c'",
      "bin/rails console -e production", "bundle exec rails db:migrate --environment=production",
      "rails runner --environment production 'p 1'",
      # Accepted over-block: inside `docker … sh -c` the rule cannot tell a search from an assignment.
      "docker exec app sh -c 'grep -rn RAILS_ENV=production config'"
    ]
    # Commands the deny rules must leave alone.
    allowed = [
      "git push origin fix/calendar-dates", "git push -u origin fix/staging-notes", "git push origin HEAD:fix/x",
      "git -C /rails push origin fix/x", "git fetch origin staging", "git log --oneline origin/staging..HEAD",
      "git diff origin/master", "git rebase --onto staging fix/a fix/b", "gh pr view 2041",
      'git commit -m "Deploy sets RAILS_ENV=production through compose"',
      'grep -rn "RAILS_ENV=production" doc Dockerfile', "grep -rn RAILS_ENV=production config",
      "RAILS_ENV=test bundle exec rake parallel:setup", "bin/rails c -e test", "bin/rails runner -e development 'p 1'"
    ]

    let(:settings) { JSON.parse(AgentInstructions.read(".claude/settings.json")) }

    it "holds deny rules only" do
      expect(settings.keys).to contain_exactly("$schema", "permissions")
      expect(settings["permissions"].keys).to eq(["deny"])
      expect(settings["permissions"]["deny"]).to all(start_with("Bash("))
    end

    it "denies pushes to staging and master, force pushes, branch deletes, merging pull requests and production" do
      expect(denied.reject { |command| AgentInstructions.denied?(command) }).to be_empty
    end

    it "allows other pushes, reads of staging and master, and commands that only mention production" do
      expect(allowed.select { |command| AgentInstructions.denied?(command) }).to be_empty
    end

    describe "the matching model" do
      it "splits on shell separators outside quotes only" do
        expect(AgentInstructions.subcommands(%(cd /x && echo "a && b"; ls | wc -l)))
          .to eq(["cd /x", %(echo "a && b"), "ls", "wc -l"])
      end

      it "matches a trailing ` *` against the bare command, and `*` against any text" do
        expect(AgentInstructions.rule_matches?("Bash(gh pr merge *)", "gh pr merge")).to be(true)
        expect(AgentInstructions.rule_matches?("Bash(git * main)", "git push origin main")).to be(true)
        expect(AgentInstructions.rule_matches?("Bash(ls *)", "lsof")).to be(false)
      end

      it "matches a deny rule past leading assignments and wrappers" do
        expect(AgentInstructions.denied?("FOO=1 timeout 5 rm -rf tmp", ["Bash(rm *)"])).to be(true)
      end
    end
  end
end
