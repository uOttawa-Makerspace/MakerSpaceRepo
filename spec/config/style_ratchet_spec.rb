# frozen_string_literal: true

require "spec_helper"

# Ratchets on hand-written styling. Each count may fall, never rise, and the number is stored below.
# A count above its stored number fails (new literal, new !important, new inline style); a count below it
# also fails, asking for the stored number to be lowered, so every removal stays removed.
#
# What is counted (plain text scans, no Rails, no database):
# - hex colour literals (#rgb, #rgba, #rrggbb, #rrggbbaa) in app/javascript and app/components stylesheets
#   (.scss, .css), outside any tokens/ folder, where design values are meant to live;
# - !important (any spacing or case) in the same stylesheets, tokens/ included;
# - inline styles in app/views and app/components ERB templates: style= attributes and style: / "style" =>
#   options passed to Rails helpers, both of which render a style attribute. Mail templates (app/views/*_mailer/
#   and layouts/mailer.*) are left out: mail clients need inline styles.
# - badges written by hand in app/views, app/components and app/helpers (.erb and .rb): one class value (a
#   string, ERB tags in it included, a list, %w or %W, or a parenthesised expression up to its first ")") that
#   holds the class badge. BadgeComponent is the one place left out, and so are mail templates. Not counted:
#   classes put together elsewhere (class_names, a variable or constant, a string that is not given as class), a
#   ternary without parentheses, a word after a "]" inside a list or after a quote inside a Ruby string, and
#   JavaScript.
# - tables written by hand in app/views and app/components (.erb and .rb): <table, tag.table and
#   content_tag :table. TableComponent, which draws the box that keeps a wide table on a phone's screen, is the
#   one place left out.
# - alert boxes written by hand in the same files: one class value (a string, a list or %w) that holds both
#   alert and an alert-... class, in either order. AlertComponent is the one place left out. Classes put
#   together in Ruby (class_names, a variable, a second string) and in JavaScript are not counted.
#   Mail templates are left out of both.
# - hand-written picture cards (the card-img-top class) in app/views: MediaCardComponent draws them;
# - hand-written dropdown menus (the dropdown-menu class) in app/views outside layouts/: LinkMenuComponent draws a
#   menu of links.
# - hand-written menus of the header bars in app/views/layouts: a class value that holds both nav-link and
#   dropdown-toggle. NavMenuComponent draws them.
# - round icon spots written by hand in app/views, app/components and app/helpers: rounded-circle in a class=
#   attribute or a class: option, with an <i> icon as the first thing inside. IconCircleComponent draws them.
#   Not counted: classes in a list or built in Ruby, ">" in a later attribute, an icon passed to a helper.
# - number cards written by hand in the same files: <h6>...</h6> directly followed by <h2. StatCardComponent draws
#   them. Labels and values made with classes or Rails helpers are not counted.
# - calendar elements written by hand in app/views (a use of calendar_texts_data): CalendarComponent draws the frame.
# - sortable headers written by hand (a call of sortTable, or the table-sort action) in app/views, app/components
#   and app/helpers. SortableHeaderComponent, which draws them, is the one place left out.
# - hand-written switches (the form-switch class) in app/views, app/components and app/helpers: SwitchComponent
#   draws a switch that sends its state at once.
# Stylesheet comments (/* */ and // to the end of the line) are stripped first: commented-out rules and the
# contrast notes that quote colours are not design values. Templates are scanned as they are.
module StyleRatchet
  ROOT = File.expand_path("../..", __dir__)
  SPEC = "spec/config/style_ratchet_spec.rb"

  HEX_COLOUR = /#(?:\h{8}|\h{6}|\h{3,4})(?![\w-])/
  IMPORTANT = /!\s*important\b/i
  INLINE_STYLE = /(?<![\w-])["']?style["']?(?:\s*=|:(?!:))/
  HAND_TABLE = /<table(?![\w-])|(?<![\w-])tag\.table\b|\bcontent_tag[\s(]+(?::table\b|["']table["'])/i
  # What follows class=, class: or "class" =>: a quoted string (an ERB tag inside it may hold the same quote), a
  # list, a %w or %W list, or a parenthesised expression, one capture each.
  CLASS_VALUE = /(?<![\w-])class["']?(?:\s*=>?|:)\s*
                 (?:"((?:<%(?:(?!%>).)*%>|[^"])*)" | '((?:<%(?:(?!%>).)*%>|[^'])*)' | \[([^\]]*)\] |
                    %[wW][\[({]([^\])}]*) | \(([^)]*)\))/mx
  CSS_COMMENT = %r{/\*.*?\*/|(?<!\S)//[^\n]*}m
  TOKENS = %r{(?:\A|/)tokens/}
  MAIL_TEMPLATE = %r{\Aapp/views/(?:[^/]+_mailer/|layouts/mailer\.)}
  # The class inside a class= attribute or a class: option.
  PICTURE_CARD = /class[=:]\s*["'][^"']*?(?<![\w-])card-img-top(?![\w-])/
  DROPDOWN_MENU = /class[=:]\s*["'][^"']*?(?<![\w-])dropdown-menu(?![\w-])/
  # A class= attribute or a class: option that holds rounded-circle, then an <i> as the first thing inside.
  ICON_CIRCLE = /(?<![\w-])class(?:=|:\s*)(["'])(?:(?!\1).)*?(?<![\w-])rounded-circle(?![\w-])(?:(?!\1).)*\1
                 [^>]*>\s*<i(?![\w-])/mx
  NUMBER_CARD = %r{<h6(?![\w-])(?:(?!</h6>).)*</h6>\s*<h2(?![\w-])}m
  HAND_CALENDAR = /(?<![\w-])calendar_texts_data\b/
  HAND_SORT = /(?<![\w-])sortTable\s*\(|(?<![\w-])table-sort#sort\b/

  HAND_SWITCH = /(?<![\w-])form-switch(?![\w-])/

  def self.header_menus(text)
    text.scan(CLASS_VALUE).count { |values| (%w[nav-link dropdown-toggle] - values.compact.first.split).empty? }
  end

  def self.strip_css_comments(text) = text.gsub(CSS_COMMENT, " ")

  def self.hex_colours(text) = strip_css_comments(text).scan(HEX_COLOUR).size

  def self.importants(text) = strip_css_comments(text).scan(IMPORTANT).size

  def self.inline_styles(text) = text.scan(INLINE_STYLE).size

  def self.hand_badges(text)
    text.scan(CLASS_VALUE).count { |values| values.compact.first.scan(/[^\s"',\[\]]+/).include?("badge") }
  end

  def self.hand_tables(text) = text.scan(HAND_TABLE).size

  def self.hand_alerts(text) = text.scan(CLASS_VALUE).count { |values| alert_box?(values.compact.first) }

  def self.alert_box?(class_value)
    classes = class_value.scan(/[^\s"',\[\]]+/)
    classes.include?("alert") && classes.any? { |name| name.start_with?("alert-") }
  end

  # The views, components and helpers that write markup, without the component that draws the thing counted.
  def self.markup_without(component)
    glob("app/{views,components,helpers}/**/*.{erb,rb}").grep_v(MAIL_TEMPLATE).grep_v(%r{/#{component}\.})
  end

  def self.picture_cards(text) = text.scan(PICTURE_CARD).size

  def self.dropdown_menus(text) = text.scan(DROPDOWN_MENU).size

  def self.icon_circles(text) = text.scan(ICON_CIRCLE).size

  def self.number_cards(text) = text.scan(NUMBER_CARD).size

  def self.hand_switches(text) = text.scan(HAND_SWITCH).size

  def self.hand_sorts(text) = text.scan(HAND_SORT).size

  def self.hand_calendars(text) = text.scan(HAND_CALENDAR).size

  def self.stylesheets = glob("app/{javascript,components}/**/*.{scss,css}")

  def self.templates = glob("app/{views,components}/**/*.erb").grep_v(MAIL_TEMPLATE)

  def self.views = templates.grep(%r{\Aapp/views/})

  def self.glob(pattern) = Dir.glob(pattern, base: ROOT).sort

  # path => count, for the files with at least one
  def self.per_file(paths, counter)
    paths.filter_map { |path| count_in(path, counter).then { |n| [path, n] if n.positive? } }.to_h
  end

  def self.count_in(path, counter) = public_send(counter, File.read(File.join(ROOT, path), encoding: "UTF-8"))

  def self.message(name, stored, per_file, fix)
    total = per_file.values.sum
    return lowered(name, stored, total) if total < stored

    "#{name} rose from #{stored} to #{total} (+#{total - stored}).\nFiles with the most: #{top(per_file)}\n" \
      "How to fix: #{fix} The stored number in #{SPEC} only ever goes down."
  end

  def self.lowered(name, stored, total)
    "#{name} fell from #{stored} to #{total} (-#{stored - total}). Good: lower its stored number in #{SPEC} " \
      "to #{total} so the gain is locked in."
  end

  def self.top(per_file) = per_file.max_by(5) { |path, n| [n, path] }.map { |path, n| "#{path} (#{n})" }.join(", ")
end

RSpec.describe "Style ratchets" do
  # name => [stored count, files, counter, how to fix]
  ratchets = {
    "Hex colour literals in stylesheets outside tokens/" => [
      29, StyleRatchet.stylesheets.grep_v(StyleRatchet::TOKENS), :hex_colours,
      "use an existing SCSS variable or CSS custom property (Bootstrap's or ours) instead of a new literal."
    ],
    "!important in stylesheets" => [
      55, StyleRatchet.stylesheets, :importants,
      "raise the selector's specificity, or set the Bootstrap variable the rule overrides, instead of !important."
    ],
    "Inline styles in view and component templates" => [
      293, StyleRatchet.templates, :inline_styles,
      "put the rule in the page's stylesheet (or use a Bootstrap utility class) instead of style= or style:."
    ],
    "Hand-written badges in views, components and helpers (literal classes; BadgeComponent and mail aside)" => [
      48, StyleRatchet.markup_without("badge_component"), :hand_badges,
      "render BadgeComponent instead of writing the badge classes."
    ],
    "Hand-written tables in views and components, TableComponent and mail templates aside" => [
      91, StyleRatchet.markup_without("table_component"), :hand_tables,
      "render TableComponent instead of writing <table>."
    ],
    "Hand-written alert boxes in views and components (literal classes; AlertComponent and mail aside)" => [
      45, StyleRatchet.markup_without("alert_component"), :hand_alerts,
      "render AlertComponent instead of writing the alert classes."
    ],
    "Hand-written picture cards in views" => [
      10, StyleRatchet.views, :picture_cards, "draw the card with MediaCardComponent."
    ],
    "Hand-written dropdown menus in views outside layouts" => [
      13, StyleRatchet.views.grep_v(%r{\Aapp/views/layouts/}), :dropdown_menus,
      "draw a menu of links with LinkMenuComponent."
    ],
    "Hand-written menus of the header bars" => [
      0, StyleRatchet.views.grep(%r{\Aapp/views/layouts/}), :header_menus, "draw the menu with NavMenuComponent."
    ],
    "Hand-written round icon spots in views, components and helpers, IconCircleComponent aside" => [
      4, StyleRatchet.markup_without("icon_circle_component"), :icon_circles, "render IconCircleComponent."
    ],
    "Hand-written number cards in views, components and helpers (an h6 label over an h2 value)" => [
      4, StyleRatchet.markup_without("stat_card_component"), :number_cards, "render StatCardComponent."
    ],
    "Hand-written switches in views, components and helpers, SwitchComponent aside" => [
      7, StyleRatchet.markup_without("switch_component"), :hand_switches,
      "render SwitchComponent for a switch that sends its state at once."
    ],
    "Hand-written sortable headers in views, components and helpers" => [
      0, StyleRatchet.markup_without("sortable_header_component"), :hand_sorts,
      "render SortableHeaderComponent in a table with table-sort."
    ],
    "Hand-written calendar elements (calendar_texts_data in views; CalendarComponent aside)" => [
      2, StyleRatchet.views, :hand_calendars, "draw the calendar with CalendarComponent."
    ]
  }

  ratchets.each do |name, (stored, files, counter, fix)|
    it "#{name} stay at #{stored}" do
      per_file = StyleRatchet.per_file(files, counter)
      expect(per_file.values.sum).to eq(stored), -> { StyleRatchet.message(name, stored, per_file, fix) }
    end
  end

  it "scans real files" do
    expect([StyleRatchet.stylesheets.size, StyleRatchet.templates.size]).to all(be > 50)
  end
end

RSpec.describe StyleRatchet do
  describe ".hex_colours" do
    it "counts 3, 4, 6 and 8 digit colours in either case" do
      expect(described_class.hex_colours("a { color: #fff; b: #FFFF; c: #ffffff; d: #ffffffaa; }")).to eq(4)
    end

    it "does not count 5 or 7 digit runs, Sass interpolation or id selectors that start with hex letters" do
      expect(described_class.hex_colours("#fffff #fffffff \#{$x} #add-new { } #bead_2 { }")).to eq(0)
    end

    it "counts several colours on one line" do
      expect(described_class.hex_colours("border: 1px solid #ccc; box-shadow: 0 0 1px #000,0 0 2px #abcdef;")).to eq(3)
    end

    it "skips colours in block and line comments" do
      css = "/* was #fff\n  and #000 */\na { color: #123456; } // not #abc\n// color: #def;"
      expect(described_class.hex_colours(css)).to eq(1)
    end

    it "keeps colours after a URL with // in it" do
      expect(described_class.hex_colours("a { background: url(http://x.test/a.png) #fff; }")).to eq(1)
    end
  end

  describe ".importants" do
    it "counts !important with or without a space and in any case" do
      css = "a { b: 1 !important; c: 2!important; d: 3 ! important; e: 4 !IMPORTANT; }"
      expect(described_class.importants(css)).to eq(4)
    end

    it "skips commented-out declarations" do
      expect(described_class.importants("// color: red !important;\n/* b: 1 !important */ c: 2 !important;")).to eq(1)
    end
  end

  describe ".header_menus" do
    it "counts a link that opens a menu of a bar, not a button's menu or a plain link of a bar" do
      erb = %(<a class="nav-link dropdown-toggle px-1"></a><a class="dropdown-toggle btn"></a><a class="nav-link"></a>)
      expect(described_class.header_menus(erb)).to eq(1)
    end
  end

  describe ".hand_tables" do
    it "counts opening table tags, not closing ones, a translation key or longer names" do
      html = %(<table class="a">\n<TABLE>\n</table><table-row><%= t("table.title") %><tbody><%= tag.tbody %>)
      expect(described_class.hand_tables(html)).to eq(2)
    end

    it "counts the Rails helpers that build a table" do
      erb = [
        %(<%= tag.table do %><% end %><%= content_tag :table do %><% end %>),
        %(<%= content_tag(:table, rows) %><%= content_tag "table", rows %><%= content_tag('table') %>),
      ].join
      expect(described_class.hand_tables(erb)).to eq(5)
    end
  end

  describe ".hand_alerts" do
    it "counts an alert box written in an HTML class, in either quote and either order" do
      html = [
        %(<div class="alert alert-info"></div><p class='alert-danger mb-2 alert'></p>),
        %(<b class="alert mb-2 alert-<%= type %>"></b>),
      ].join
      expect(described_class.hand_alerts(html)).to eq(3)
    end

    it "counts one written in the class given to a Rails helper, as a string or a list" do
      erb = [
        %(<%= tag.div "x", class: 'mb-2 alert alert-danger' %><%= tag.div "x", "class" => "alert alert-info" %>),
        %(<%= tag.div "x", :class => "alert-info alert" %><%= tag.div class: ["alert", "alert-info"] %>),
        %(<%= tag.div class: %w[alert-info mb-2 alert] %>),
      ].join
      expect(described_class.hand_alerts(erb)).to eq(5)
    end

    it "does not count other classes that hold the word, one half alone, or a JavaScript alert" do
      html = [
        %(<i class="custom-alert alert-icon" data-x="flash-alert alert-x"></i><b class="alert"></b>),
        %(<p class="alert-link"></p><div data-class="alert alert-info"></div><script>alert("a")</script>),
      ].join
      expect(described_class.hand_alerts(html)).to eq(0)
    end
  end

  describe ".markup_without" do
    it "holds views and components, templates and classes, without mail templates" do
      files = described_class.markup_without("alert_component")

      expect(files).to include("app/views/layouts/application.html.erb", "app/components/table_component.html.erb",
                               "app/components/table_component.rb")
      expect(files.grep(StyleRatchet::MAIL_TEMPLATE)).to eq([])
    end

    it "leaves out the named component's class and template, and nothing that only ends like it" do
      expect(described_class.markup_without("table_component").grep(%r{/table_component\.})).to eq([])
      expect(described_class.markup_without("component")).to include("app/components/alert_component.rb")
    end
  end

  describe ".hand_switches" do
    it "counts each switch, and no longer name" do
      expect(described_class.hand_switches(%(<div class="form-check form-switch"><p class="form-switcher">))).to eq(1)
    end
  end

  describe ".hand_calendars" do
    it "counts each calendar element given the words, and no longer name" do
      erb = "<%= tag.attributes(data: calendar_texts_data) %> <%= calendar_texts_data.merge(a: 1) %> " \
            "calendar_texts_database"
      expect(described_class.hand_calendars(erb)).to eq(2)
    end
  end

  describe ".inline_styles" do
    it "counts style= attributes with either quote" do
      html = %(<div style="color: red"></div><p style='x'></p><b style = "y"></b>)
      expect(described_class.inline_styles(html)).to eq(3)
    end

    it "does not count data-style=, font-style: or list-style:" do
      html = %(<i data-style="a" class="x" title="font-style: italic; list-style: none">)
      expect(described_class.inline_styles(html)).to eq(0)
    end

    it "counts style: and style => options given to Rails helpers" do
      erb = %(<%= link_to "a", b, style: "x" %><%= tag.div style:"y" %>) +
            %(<%= f.text_field :c, :style => "z", "style" => "w" %>)
      expect(described_class.inline_styles(erb)).to eq(4)
    end
  end

  describe ".hand_badges" do
    it "counts a badge written in an HTML class, in either quote and any position" do
      html = [
        %(<span class="badge text-bg-info"></span><a class='bg-primary badge'></a>),
        %(<span class="badge <%= colour %>"></span><span class="badge"></span>),
      ].join
      expect(described_class.hand_badges(html)).to eq(4)
    end

    it "counts one written in the class given to a Rails helper, as a string or a list" do
      erb = [
        %(<%= tag.span "x", class: 'badge text-bg-primary' %><%= tag.span "x", "class" => "badge" %>),
        %(<%= tag.span class: ["badge", "text-bg-info"] %><%= tag.span class: %w[badge mb-2] %>),
      ].join
      expect(described_class.hand_badges(erb)).to eq(4)
    end

    it "counts one whose class value holds another quoted string first, or is a parenthesised ternary or a %W list" do
      erb = [
        %(<span class="<%= on ? "active" : "" %> badge"></span><span class='<%= t 'x' %> badge'></span>),
        %(<%= tag.span class: (on ? "badge a" : "badge b") %><%= tag.span class: %W[badge \#{colour}] %>),
      ].join
      expect(described_class.hand_badges(erb)).to eq(4)
    end

    it "does not count other classes that hold the word, or the word outside a class" do
      html = [
        %(<i class="log-badge badge_list badges"></i><b id="badge" data-class="badge"></b>),
        %(<p>Get a badge</p><%= t("lockers.held_payments.badge") %>),
      ].join
      expect(described_class.hand_badges(html)).to eq(0)
    end
  end

  describe ".markup_without" do
    it "holds views, components and helpers, templates and classes, without mail templates" do
      files = described_class.markup_without("badge_component")

      expect(files).to include("app/views/layouts/application.html.erb", "app/components/alert_component.html.erb",
                               "app/components/alert_component.rb", "app/helpers/locker_rentals_helper.rb")
      expect(files.grep(StyleRatchet::MAIL_TEMPLATE)).to eq([])
    end

    it "leaves out the named component's class and template, and nothing that only ends like it" do
      expect(described_class.markup_without("alert_component").grep(%r{/alert_component\.})).to eq([])
      expect(described_class.markup_without("badge_component"))
        .to include("app/components/deleted_account_badge_component.html.erb")
    end
  end

  describe ".picture_cards and .dropdown_menus" do
    it "count the class itself, not a longer class or an id that contains it" do
      html = %(<img class="card-img-top w-100"><ul class="dropdown-menu dropdown-menu-end" id="sort-dropdown-menu">) +
             %(<b class="card-img-top-left"></b><%= x class: "card-img-top" %><style>.dropdown-menu { }</style>)
      expect([described_class.picture_cards(html), described_class.dropdown_menus(html)]).to eq([2, 1])
    end
  end

  describe ".icon_circles" do
    it "counts a round element that starts with an icon, over one line or several" do
      html = %(<div class="rounded-circle p-3">\n  <i class="fa-solid fa-x"></i></div>) +
             %(<span class="d-flex rounded-circle"\n      style="width: 72px;">\n<i class="fa-x"></i></span>)
      expect(described_class.icon_circles(html)).to eq(2)
    end

    it "counts single quotes and the class: option of a Rails helper" do
      html = [
        %(<div class='rounded-circle'><i></i></div>),
        %(<%= tag.div class: "rounded-circle p-3" do %>\n  <i class="fa-x"></i><% end %>),
        %(<%= tag.span class: 'rounded-circle' do %><i></i><% end %>),
      ].join
      expect(described_class.icon_circles(html)).to eq(3)
    end

    it "does not count initials, a step number, a picture or a longer class" do
      html = %(<div class="rounded-circle"><%= name.first %></div><div class="rounded-circle"><span>1</span></div>) +
             %(<div class="rounded-circle"></div><i class="x"></i><b class="rounded-circle-x"><i></i></b>)
      expect(described_class.icon_circles(html)).to eq(0)
    end
  end

  describe ".number_cards" do
    it "counts an h6 label directly followed by an h2 value" do
      html = %(<h6 class="small"><%= t("a") %></h6>\n  <h2 class="fw-bold">3</h2>) * 2
      expect(described_class.number_cards(html)).to eq(2)
    end

    it "does not count a heading on its own, or with something between" do
      html = %(<h6>a</h6><p>b</p><h2>c</h2><h2>d</h2><h6>e</h6><h5>f</h5>)
      expect(described_class.number_cards(html)).to eq(0)
    end
  end

  describe ".hand_sorts" do
    it "counts a call of sortTable and the table-sort action, not a longer name or a word alone" do
      html = "<span onclick=\"sortTable('a', 1)\"></span><b onclick=\"sortTable ('a', 2)\"></b> " \
             "resortTable( sortTable table-sort <button data-action=\"table-sort#sort\"></button>"

      expect(described_class.hand_sorts(html)).to eq(3)
    end
  end

  describe "file selection" do
    it "leaves tokens/ out of the hex colour scan" do
      paths = %w[app/javascript/stylesheets/tokens/_primitives.scss app/javascript/stylesheets/home.scss]
      expect(paths.grep_v(StyleRatchet::TOKENS)).to eq(%w[app/javascript/stylesheets/home.scss])
    end

    it "leaves mail templates out of the inline style scan" do
      paths = %w[app/views/msr_mailer/welcome.html.erb app/views/layouts/mailer.html.erb app/views/users/show.html.erb]
      expect(paths.grep_v(StyleRatchet::MAIL_TEMPLATE)).to eq(%w[app/views/users/show.html.erb])
      expect(StyleRatchet.templates).to include("app/views/layouts/application.html.erb")
    end
  end

  describe ".message" do
    let(:per_file) { { "a.scss" => 1, "b.scss" => 5, "c.scss" => 3 } }

    it "says what rose, by how much, where, and how to fix it" do
      text = described_class.message("Hex colours", 7, per_file, "Use a token.")
      expect(text).to include("Hex colours rose from 7 to 9 (+2)", "b.scss (5), c.scss (3), a.scss (1)", "Use a token.")
    end

    it "asks for the stored number to be lowered when the count fell" do
      text = described_class.message("Hex colours", 12, per_file, "")
      expect(text).to include("fell from 12 to 9 (-3)", "to 9 so the gain")
    end
  end
end
