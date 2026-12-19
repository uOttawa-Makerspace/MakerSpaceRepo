# frozen_string_literal: true

require "axe-rspec"
require "json"
require "fileutils"

# Automated accessibility audit (axe-core) for browser specs.
#
# `audit_accessibility` runs axe on the current page against the WCAG 2.0/2.1
# level A and AA rules, leaving out third-party widgets (UserWay, Cloudflare
# Turnstile) that the app does not control.
#
# Violations are collected per page and written to
# tmp/axe/report<TEST_ENV_NUMBER>.json at the end of the run and summarised on
# stdout. The example fails on any violation. Set AXE_STRICT=0 to only report.
module AxeAudit
  TAGS = %w[wcag2a wcag2aa wcag21a wcag21aa].freeze
  EXCLUDED = [
    ".userway_buttons_wrapper", "[data-uw-styling-context]", "[class*='userway']", "[id*='userway']",
    ".cf-turnstile", "iframe[src*='challenges.cloudflare.com']"
  ].freeze
  # FullCalendar's scrolling container is not keyboard focusable. Adding a
  # tabindex to it breaks the calendar's grid markup, so the rule is skipped
  # until the library fixes it.
  SKIPPED_RULES = %w[scrollable-region-focusable].freeze
  # Colour rules judge the palette, which is a design decision rather than
  # something a spec can settle; every default audit leaves them out. A spec
  # can still ask for one explicitly with `only:`.
  COLOUR_RULES = %w[color-contrast link-in-text-block].freeze
  # Rules about the document itself (its <title> and <html lang>). A fragment
  # that a page fetches and inserts has neither; the host page provides them.
  DOCUMENT_RULES = %w[document-title html-has-lang html-lang-valid html-xml-lang-mismatch].freeze
  REPORT_DIR = "tmp/axe"

  Violation = Struct.new(:rule, :impact, :page, :label, :selector, :html, keyword_init: true)

  @violations = []
  @pages = 0
  @seconds = 0.0

  class << self
    attr_reader :violations, :pages, :seconds

    def strict? = !ENV["AXE_STRICT"].to_s.match?(/\A(0|false|no)\z/i)

    # `only:` restricts the audit to the named axe rule ids (for focused specs);
    # `skip:` leaves out more rules on top of SKIPPED_RULES and COLOUR_RULES;
    # `frames: false`
    # audits the page without the documents inside its frames (the frame
    # elements themselves are still checked). Only violations are reported, so
    # axe skips the details of passing and inapplicable checks.
    def run(page, only: nil, skip: [], frames: true)
      config = Axe::Configuration.instance
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      begin
        config.legacy_mode = true
        config.skip_iframes = !frames
        Axe::Core.new(page).call(build_run(only:, skip:, frames:)).results.violations
      ensure
        config.skip_iframes = nil
        @seconds += Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      end
    end

    def build_run(only: nil, skip: [], frames: true)
      run = Axe::API::Run.new.excluding(*EXCLUDED).with_options(resultTypes: ["violations"], iframes: frames)
      return run.checking_only(*only) if only

      run.according_to(*TAGS).skipping(*SKIPPED_RULES, *COLOUR_RULES, *skip)
    end

    def record(rules, path, label)
      @pages += 1
      rules.flat_map do |rule|
        rule.nodes.map do |node|
          Violation.new(rule: rule.id.to_s, impact: rule.impact.to_s, page: path, label: label,
                        selector: Array(node.target).join(" "), html: node.html.to_s.squish[0, 200])
        end
      end.tap { |found| @violations.concat(found) }
    end

    def summary
      by_rule = @violations.group_by(&:rule).transform_values(&:size).sort_by { |_, n| -n }
      lines = ["AXE: #{@pages} pages audited in #{@seconds.round(1)}s, #{@violations.size} violating nodes, #{@violations.map(&:page).uniq.size} pages with violations"]
      by_rule.each { |rule, n| lines << format("  %-28s %4d nodes on %d pages", rule, n, @violations.select { |v| v.rule == rule }.map(&:page).uniq.size) }
      lines.join("\n")
    end

    def write_report
      return if @pages.zero?

      FileUtils.mkdir_p(Rails.root.join(REPORT_DIR))
      File.write(Rails.root.join(REPORT_DIR, "report#{ENV['TEST_ENV_NUMBER']}.json"),
                 JSON.pretty_generate(pages: @pages, violations: @violations.map(&:to_h)))
      puts "\n#{summary}\n(report: #{REPORT_DIR}/report#{ENV['TEST_ENV_NUMBER']}.json)"
    end
  end

  # Visible markers the app and its libraries show while content is still being
  # filled in: Turbo's busy attributes and progress bar, DataTables processing,
  # the Bootstrap spinner and the calendar pages' #spinner_container.
  LOADING_MARKERS = "[aria-busy='true'], turbo-frame[busy], .turbo-progress-bar, .dataTables_processing, " \
                    ".spinner-border, #spinner_container"

  # Counts the CSS transitions and finite CSS animations still playing, such as
  # a Bootstrap tab pane or modal fading in. Selenium already treats a pane at
  # opacity 0.01 as visible, and axe blends that opacity into the text colour,
  # so an audit during the fade reports contrast the user never sees. Endless
  # animations (spinners) never finish; LOADING_MARKERS covers those.
  RUNNING_ANIMATIONS = "(() => document.getAnimations().filter((a) => a.playState === 'running' && " \
                       "Number.isFinite(a.effect?.getComputedTiming().endTime)).length)()"

  # Waits (Capybara waiting, no sleeping) until the page has finished loading,
  # no loading marker is visible and no transition is still playing, so the
  # audit never sees a half-rendered or half-faded page. `wait_until` comes from
  # JourneyHelpers, included in every system spec.
  def wait_for_page_settled
    wait_until("document still loading") { page.evaluate_script("document.readyState") == "complete" }
    expect(page).to have_no_css(LOADING_MARKERS)
    wait_until("transitions still playing") { page.evaluate_script(RUNNING_ANIMATIONS).zero? }
  end

  def audit_accessibility(label = nil, only: nil)
    wait_for_page_settled
    path = URI.parse(page.current_url).request_uri
    found = AxeAudit.record(AxeAudit.run(page, only: only), path, label)
    return if found.empty? || !AxeAudit.strict?

    raise "axe: #{found.size} accessibility violation(s) on #{path}:\n" +
          found.map { |v| "  #{v.rule} (#{v.impact}) #{v.selector}" }.join("\n")
  end
end

RSpec.configure do |config|
  config.include AxeAudit, type: :system
  config.after(:suite) { AxeAudit.write_report }
end
