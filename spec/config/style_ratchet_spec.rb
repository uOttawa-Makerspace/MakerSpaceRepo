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
# - hand-written picture cards (the card-img-top class) in app/views: MediaCardComponent draws them;
# - hand-written dropdown menus (the dropdown-menu class) in app/views outside layouts/: LinkMenuComponent draws a
#   menu of links.
# Stylesheet comments (/* */ and // to the end of the line) are stripped first: commented-out rules and the
# contrast notes that quote colours are not design values. Templates are scanned as they are.
module StyleRatchet
  ROOT = File.expand_path("../..", __dir__)
  SPEC = "spec/config/style_ratchet_spec.rb"

  HEX_COLOUR = /#(?:\h{8}|\h{6}|\h{3,4})(?![\w-])/
  IMPORTANT = /!\s*important\b/i
  INLINE_STYLE = /(?<![\w-])["']?style["']?(?:\s*=|:(?!:))/
  CSS_COMMENT = %r{/\*.*?\*/|(?<!\S)//[^\n]*}m
  TOKENS = %r{(?:\A|/)tokens/}
  MAIL_TEMPLATE = %r{\Aapp/views/(?:[^/]+_mailer/|layouts/mailer\.)}
  # The class inside a class= attribute or a class: option.
  PICTURE_CARD = /class[=:]\s*["'][^"']*?(?<![\w-])card-img-top(?![\w-])/
  DROPDOWN_MENU = /class[=:]\s*["'][^"']*?(?<![\w-])dropdown-menu(?![\w-])/

  def self.strip_css_comments(text) = text.gsub(CSS_COMMENT, " ")

  def self.hex_colours(text) = strip_css_comments(text).scan(HEX_COLOUR).size

  def self.importants(text) = strip_css_comments(text).scan(IMPORTANT).size

  def self.inline_styles(text) = text.scan(INLINE_STYLE).size

  def self.picture_cards(text) = text.scan(PICTURE_CARD).size

  def self.dropdown_menus(text) = text.scan(DROPDOWN_MENU).size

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
      56, StyleRatchet.stylesheets, :importants,
      "raise the selector's specificity, or set the Bootstrap variable the rule overrides, instead of !important."
    ],
    "Inline styles in view and component templates" => [
      306, StyleRatchet.templates, :inline_styles,
      "put the rule in the page's stylesheet (or use a Bootstrap utility class) instead of style= or style:."
    ],
    "Hand-written picture cards in views" => [
      10, StyleRatchet.views, :picture_cards, "draw the card with MediaCardComponent."
    ],
    "Hand-written dropdown menus in views outside layouts" => [
      13, StyleRatchet.views.grep_v(%r{\Aapp/views/layouts/}), :dropdown_menus,
      "draw a menu of links with LinkMenuComponent."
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

  describe ".picture_cards and .dropdown_menus" do
    it "count the class itself, not a longer class or an id that contains it" do
      html = %(<img class="card-img-top w-100"><ul class="dropdown-menu dropdown-menu-end" id="sort-dropdown-menu">) +
             %(<b class="card-img-top-left"></b><%= x class: "card-img-top" %><style>.dropdown-menu { }</style>)
      expect([described_class.picture_cards(html), described_class.dropdown_menus(html)]).to eq([2, 1])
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
