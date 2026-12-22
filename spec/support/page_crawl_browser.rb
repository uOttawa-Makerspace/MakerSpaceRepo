# frozen_string_literal: true

require "zlib"

# Browser crawl over one page per view template, split into SHARDS examples
# (spec/system/page_crawl/shard_*_spec.rb) so the parallel runner can spread it
# over its workers.
#
# Each shard builds the crawl world (spec/support/page_crawl.rb), and a Rack
# probe requests every crawlable GET route, notes which view rendered each 200
# HTML answer and keeps the first page for each view: signed in as the admin,
# plus the pages only a guest reaches (login, sign-up, password reset). The
# shard then opens the pages of the views it owns (a stable hash of the view's
# key) in headless Chrome, audits them with axe (spec/support/axe_audit.rb) and
# expects no SEVERE console error outside spec/support/js_error_allowlist.rb.
# Each page is then opened again at 390px wide, as the same role, and checked
# by spec/support/phone_check.rb: nothing crosses the screen edge, and every
# visible menu button leads to something usable (each distinct menu is tapped
# open once per role). One shard also opens a page under each area bar on a
# phone as a regular, a volunteer program member and a staff user, whose menus
# differ from the admin's (Browser::AREA_PAGES).
# The no-500 breadth check for all roles lives in
# spec/requests/page_crawl_spec.rb.
#
# Three committed lists, each checked by the shard that owns an entry:
# - templates.yml: every crawled view. It may only grow: a view that is no
#   longer crawled fails with its name, and a newly crawled one must be added.
# - axe_baseline.yml: known axe violations (view => rule => violating nodes).
#   It may only shrink: a violation it does not list fails, and so does a
#   listed one that no longer occurs.
# - phone_baseline.yml: known phone problems (view, or the path for an area
#   role => role => problems, one line for each occurrence), with the same
#   rule: it may only shrink.
#
# The colour rules are left out (colour is a design decision), and so are the
# documents inside frames (outside sites, stored PDFs, SCORM packages): the
# frame elements themselves are checked. Fragments (markup a page fetches and
# inserts) skip the rules about the document's title and language, which the
# host page provides. Faker is seeded and the server clock is fixed for the
# whole example (building and probing the world, and every page the browser
# opens), so the records, the crawled views and the markup the server renders
# are the same on every run, whatever the real date. The browser, and the page
# scripts in it, keep the real clock; spec/support/server_date_header.rb
# keeps the session cookie valid on it.
# The browser resolves no outside host
# (see --host-resolver-rules in spec/support/system.rb), so embedded videos,
# their thumbnails and wiki frames stay offline.
module PageCrawl
  # Settings and pure helpers of the browser crawl.
  module Browser
    SHARDS = 5
    # The pages whose area bar is checked for the roles other than guest and
    # admin, each with the id of the menu its bar must have (nil: a bar without
    # a menu button). A regular and a staff user open one page under each bar
    # they can open. The volunteer program member opens only the two whose menus
    # differ from a regular user's; its MakerRoom and Job Orders menus are the
    # same. One shard visits them all.
    AREA_PAGES = {
      "regular" => { "/sub_space_booking" => "navbarSubSpaceBooking", "/volunteers" => nil,
                     "/development_programs" => "devprog-nav", "/job_orders/landing" => "navbarJobOrders" },
      "volunteer" => { "/volunteers" => "volunteerNavbarContent", "/development_programs" => "devprog-nav" },
      "staff" => { "/sub_space_booking" => "navbarSubSpaceBooking", "/volunteers" => "volunteerNavbarContent",
                   "/development_programs" => "devprog-nav", "/job_orders/landing" => "navbarJobOrders",
                   "/staff_dashboard" => "staffNavbarContent",
                   "/locker_rentals/assign_locker" => "adminNavbarContent" }
    }.freeze
    AREA_BAR = ".navbar-staff"
    AREA_SHARD = 0
    DIR = "spec/system/page_crawl"
    CLOCK = Time.utc(2027, 3, 16, 16) # noon in Toronto
    FAKER_SEED = 20_270_316
    RENDERED = /\Arender_(template|partial)\.action_view\z/

    module_function

    def shard_of(key) = Zlib.crc32(key) % SHARDS

    def templates_file = Rails.root.join(DIR, "templates.yml")
    def baseline_file = Rails.root.join(DIR, "axe_baseline.yml")
    def phone_baseline_file = Rails.root.join(DIR, "phone_baseline.yml")

    # The key of a rendered view: "gem-name:path" inside a loaded gem,
    # "bundle:path" elsewhere under the bundle path, otherwise its path under
    # app/views or under the app root. Gems come first because a bundle can sit
    # inside the app (vendor/bundle on CI). Anything else is an error, so a key
    # is never a machine-specific absolute path.
    def view_key(identifier)
      gem_key(identifier) || app_key(identifier) ||
        raise(ArgumentError, "view outside the app and its gems: #{identifier}")
    end

    def gem_key(identifier)
      gem = Gem.loaded_specs.values.find { |spec| identifier.start_with?("#{spec.full_gem_path}/") }
      return "#{gem.name}:#{identifier.delete_prefix("#{gem.full_gem_path}/")}" if gem

      bundle = "#{Bundler.bundle_path}/"
      "bundle:#{identifier.delete_prefix(bundle)}" if identifier.start_with?(bundle)
    end

    def app_key(identifier)
      roots = [Rails.root.join("app/views").to_s, Rails.root.to_s]
      root = roots.find { |dir| identifier.start_with?("#{dir}/") }
      identifier.delete_prefix("#{root}/") if root
    end

    # Lines for each key and rule whose node count differs from the baseline.
    def baseline_changes(actual, baseline)
      (actual.keys | baseline.keys).sort.flat_map do |key|
        now = actual.fetch(key, {})
        was = baseline.fetch(key, {})
        (now.keys | was.keys).sort.filter_map do |rule|
          "#{key}: #{rule} #{was[rule] || 0} -> #{now[rule] || 0} nodes" unless now[rule] == was[rule]
        end
      end
    end

    # The part of the phone baseline the shard checks: the area roles' entries
    # belong to AREA_SHARD, every other entry to the shard of its page.
    def phone_baseline(known, shard)
      known.to_h { |key, roles| [key, roles.select { |role, _| phone_shard(key, role) == shard }] }
           .reject { |_, roles| roles.empty? }
    end

    def phone_shard(key, role) = AREA_PAGES.key?(role) ? AREA_SHARD : shard_of(key)

    # Lines for each key and role whose phone problems differ from the baseline:
    # "+" for a problem the baseline does not list, "-" for a listed one that no
    # longer occurs. A problem found twice on a page is listed twice.
    def phone_changes(actual, baseline)
      now = phone_lines(actual)
      was = phone_lines(baseline)
      surplus(now, was).map { |line| "+ #{line}" } + surplus(was, now).map { |line| "- #{line}" }
    end

    # The lines, one for each copy that `others` does not match.
    def surplus(lines, others)
      counts = others.tally
      lines.tally.flat_map { |line, count| [line] * [count - counts.fetch(line, 0), 0].max }
    end

    def phone_lines(by_key)
      by_key.sort.flat_map do |key, roles|
        roles.sort.flat_map { |role, problems| problems.map { |problem| "#{key} (#{role}): #{problem}" } }
      end
    end
  end

  # Example helpers for the crawl shards.
  module BrowserCrawl
    # key => [path, fragment] for the first crawlable route that answers 200
    # with HTML rendered by that view (or, when no view renders it, by the route
    # itself), for a fresh probe session signed in as the admin when asked. A
    # fragment is markup without an <html> element, which a page fetches and
    # inserts into itself.
    def crawl_pages(world, sign_in:)
      probe = ActionDispatch::Integration::Session.new(Rails.application)
      sign_in_probe(probe) if sign_in
      PageCrawl.routes.each_with_object({}) do |route, pages|
        path = crawlable_path(route, world) or next
        key = rendered_view(probe, path) || route.path_spec
        pages[key] ||= [path, fragment?(probe.response)] if html_page?(probe.response)
      end
    end

    def crawlable_path(route, world)
      PageCrawl.fill(route, world).first unless PageCrawl.skip_reason(route)
    end

    def html_page?(response) = response.status == 200 && response.media_type == "text/html"

    def fragment?(response) = !response.body.match?(/<html[\s>]/i)

    # Signs in through the login form, with its CSRF token (forgery protection is on).
    def sign_in_probe(probe)
      probe.get login_path
      token = Nokogiri::HTML(probe.response.body).at_css("meta[name='csrf-token']")["content"]
      probe.post login_authentication_path,
                 params: { username_email: admin.username, password: PageCrawl::PASSWORD, authenticity_token: token }
    end

    # Requests the path and returns the key of the view that rendered the
    # answer: the outermost template, or the outermost partial when the action
    # renders only a partial; nil when no view rendered it (a file or a redirect).
    def rendered_view(probe, path)
      events = []
      ActiveSupport::Notifications.subscribed(->(event) { events << event }, Browser::RENDERED) { probe.get path }
      view = events.reverse.find { |e| e.name.start_with?("render_template") } || events.last
      view && Browser.view_key(view.payload[:identifier])
    end

    # Opens each page as `role`; collects the axe rule counts by key and the
    # console errors by path. A fragment is audited without the rules about the
    # document. Then the same pages are opened again on a phone and checked
    # (spec/support/phone_check.rb): the problems go by key and role.
    def crawl(pages, role, found)
      pages.each { |key, (path, fragment)| audit_on_desktop(key, path, fragment, found) }
      crawl_on_phone(pages, role, found)
    end

    def audit_on_desktop(key, path, fragment, found)
      visit path
      expect(page).to have_css("body")
      wait_for_page_settled
      note_axe_violations(key, path, fragment, found)
      note_console_errors(found, path)
    end

    def crawl_on_phone(pages, role, found)
      opened = Set.new
      on_phone do
        pages.each do |key, (path, _fragment)|
          visit path
          check_on_phone(key, path, role, opened, found)
        end
      end
    end

    # Opens the AREA_PAGES of each of the users, keyed by role, on a phone. A
    # role sent away from one of its pages fails the crawl, and so does a page
    # whose bar does not have the menu button listed for the role.
    def crawl_area_pages(users, found)
      users.each do |role, user|
        log_in_as(user)
        opened = Set.new
        on_phone do
          Browser::AREA_PAGES.fetch(role).each { |path, menu| check_area_page(path, menu, role, opened, found) }
        end
      end
    end

    def check_area_page(path, menu, role, opened, found)
      visit path
      expect(page).to have_current_path(path, ignore_query: true)
      check_on_phone(path, path, role, opened, found)
      expect_area_menu(menu, "#{path} as #{role}")
    end

    # The page has one area bar, whose only menu button opens `menu` (nil: it has no button).
    def expect_area_menu(menu, shown)
      expect(page).to have_css(Browser::AREA_BAR, count: 1)
      menus = page.all("#{Browser::AREA_BAR} .navbar-toggler", minimum: 0).map { |button| button["data-bs-target"] }
      expect(menus).to eq(menu ? ["##{menu}"] : []), "#{shown} shows the area menus #{menus}"
    end

    # Records the problems of the page open on the phone under its key and role.
    def check_on_phone(key, path, role, opened, found)
      expect(page).to have_css("body")
      wait_for_built_page
      problems = phone_problems(role, opened)
      (found[:phone][key] ||= {})[role] = problems if problems.any?
      note_console_errors(found, path)
    end

    def note_axe_violations(key, path, fragment, found)
      skip = fragment ? AxeAudit::DOCUMENT_RULES : []
      violations = AxeAudit.record(AxeAudit.run(page, skip:, frames: false), path, key)
      found[:axe][key] = violations.map(&:rule).tally.sort.to_h if violations.any?
    end

    def note_console_errors(found, path)
      messages = JsErrorCheck.collect(page).map { |e| e[:message] }
      (found[:errors][path] ||= []).concat(messages) if messages.any?
    end

    def area_users(world)
      users = { "regular" => :regular_user, "volunteer" => :volunteer_with_volunteer_program, "staff" => :staff }
              .transform_values { |trait| create(:user, trait) }
      world.fix_user_names
      users.each_value(&:reload)
    end

    def owned(list, shard) = list.select { |key| Browser.shard_of(key) == shard }

    def new_violation_details(actual, baseline)
      AxeAudit.violations.select { |v| actual.dig(v.label, v.rule).to_i > baseline.dig(v.label, v.rule).to_i }
              .map { |v| "  #{v.label} #{v.rule}: #{v.selector} #{v.html}" }
    end

    def report_file(shard) = Rails.root.join(AxeAudit::REPORT_DIR, "page_crawl_shard#{shard}.yml")

    def write_report(shard, crawled, found)
      FileUtils.mkdir_p(Rails.root.join(AxeAudit::REPORT_DIR))
      report_file(shard).write({ "templates" => crawled.sort, "axe" => found[:axe].sort.to_h,
                                 "phone" => found[:phone].sort.to_h }.to_yaml)
    end
  end
end

RSpec.shared_examples "a browser page crawl shard" do |shard|
  include PageCrawl::BrowserCrawl
  include ActiveSupport::Testing::TimeHelpers

  let!(:admin) { create(:user, :admin) }

  around do |example|
    Faker::Config.random = Random.new(PageCrawl::Browser::FAKER_SEED)
    travel_to(PageCrawl::Browser::CLOCK) { example.run }
  ensure
    Faker::Config.random = nil
  end

  before do
    stub_shopify_admin!
    allow(LockerOption).to receive(:locker_product_info).and_return({ variants: {} })
  end

  it "opens its views without new axe violations or SEVERE console errors" do
    shard_files = Rails.root.glob("#{PageCrawl::Browser::DIR}/shard_*_spec.rb")
    expect(shard_files.size).to eq(PageCrawl::Browser::SHARDS)

    world = PageCrawl::World.new(self)
    # before the crawl, so its paths and sign-ins use the fixed, long names
    world.fix_user_names
    world.fix_space_names
    admin.reload
    admin_pages = crawl_pages(world, sign_in: true)
    guest_pages = crawl_pages(world, sign_in: false).except(*admin_pages.keys)
    admin_pages.select! { |key, _| PageCrawl::Browser.shard_of(key) == shard }
    guest_pages.select! { |key, _| PageCrawl::Browser.shard_of(key) == shard }

    found = { axe: {}, phone: {}, errors: {} }
    crawl(guest_pages, "guest", found)
    log_in_as(admin)
    crawl(admin_pages, "admin", found)
    visit root_path
    expect_signed_in # the session lasted the whole crawl
    crawl_area_pages(area_users(world), found) if shard == PageCrawl::Browser::AREA_SHARD

    crawled = admin_pages.keys + guest_pages.keys
    expected = owned(YAML.safe_load_file(PageCrawl::Browser.templates_file), shard)
    known = YAML.safe_load_file(PageCrawl::Browser.baseline_file)
    baseline = known.slice(*owned(known.keys, shard))
    changes = PageCrawl::Browser.baseline_changes(found[:axe], baseline)
    phone_known = YAML.safe_load_file(PageCrawl::Browser.phone_baseline_file) || {}
    phone_baseline = PageCrawl::Browser.phone_baseline(phone_known, shard)
    phone_changes = PageCrawl::Browser.phone_changes(found[:phone], phone_baseline)
    write_report(shard, crawled, found) if changes.any? || phone_changes.any? || ENV["CRAWL_REPORT"]

    aggregate_failures do
      gone = expected - crawled
      expect(gone).to eq([]), "Views no longer crawled (the list only grows): #{gone.sort.join(', ')}"
      added = crawled - expected
      expect(added).to eq([]), "Newly crawled views, add them to templates.yml: #{added.sort.join(', ')}"
      expect(changes).to be_empty, <<~MSG
        The axe results differ from #{PageCrawl::Browser::DIR}/axe_baseline.yml:
        #{changes.join("\n")}
        New violations (fix them; the baseline only shrinks):
        #{new_violation_details(found[:axe], baseline).join("\n")}
        A count that went down is a fix: copy the lower counts from
        #{report_file(shard).relative_path_from(Rails.root)} into the baseline.
      MSG
      expect(phone_changes).to be_empty, <<~MSG
        The phone checks (#{PhoneCheck::WIDTH}px wide) differ from #{PageCrawl::Browser::DIR}/phone_baseline.yml:
        #{phone_changes.join("\n")}
        "+" is a new problem: fix the page (the baseline only shrinks). "-" is a listed problem that no
        longer occurs: remove it from the baseline. #{report_file(shard).relative_path_from(Rails.root)}
        holds what this shard found.
      MSG
      expect(found[:errors]).to eq({})
    end
  end
end
