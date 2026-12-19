require "rails_helper"

# Pill tab links take their weight from --bs-nav-link-font-weight (accessibility.scss). A font-weight utility on one
# would win, being !important. Checked in every view, component and helper that builds pills (mentions nav-pills)
# and in the partials those files render by name. The unit is one HTML start tag (with any ERB inside it), one ERB
# tag, or one Ruby expression in a .rb file: nav-link and an fw-* class may not appear in the same unit, whatever
# form the class list takes (string, interpolation, %w[], array, class_names). Class lists built in a variable in
# one unit and used in another, and pills built in JavaScript, are not seen.
module PillWeightScan
  NAV_LINK = /(?<![\w-])nav-link(?![\w-])/
  WEIGHT = /(?<![\w-])fw-[a-z]/
  # Possessive (`*+`): a start tag that never closes fails once, with no retry of how its ERB tags could be split.
  ERB_UNITS = /<[a-zA-Z](?:<%.*?%>|[^<>])*+>|<%.*?%>/m
  RENDERED = %r{render[\s(]+(?:partial:\s*)?["']([\w/]+)["']}
  ROOT = Rails.root

  def self.pill_files
    sources = ROOT.glob("app/{views,components,helpers}/**/*.{erb,rb}").select { |p| p.read.include?("nav-pills") }
    (sources + sources.flat_map { |path| rendered_partials(path) }).uniq
  end

  def self.rendered_partials(path)
    path.read.scan(RENDERED).flatten.flat_map do |name|
      dir = name.include?("/") ? ROOT.join("app/views", File.dirname(name)) : path.dirname
      dir.glob("_#{File.basename(name)}.*erb")
    end
  end

  def self.units(source, erb:) = erb ? source.scan(ERB_UNITS) : ruby_expressions(source)

  # Lines joined until their brackets balance, so a call over several lines is one unit.
  def self.ruby_expressions(source)
    depth = 0
    source.each_line.slice_after { |line| (depth += line.count("([{") - line.count(")]}")) <= 0 }.map(&:join)
  end

  def self.weighted(source, erb:) = units(source, erb:).select { |unit| unit.match?(NAV_LINK) && unit.match?(WEIGHT) }

  def self.weighted_links(path)
    weighted(path.read, erb: path.extname == ".erb").map { |unit| "#{path.relative_path_from(ROOT)}: #{unit.squish}" }
  end
end

# The purpose tokens as the page receives them, read from the compiled CSS.
module ThemeTokens
  # The custom properties the page receives, read from the compiled CSS: :root for the light
  # theme, then the dark theme's overrides on top.
  def token_maps
    @token_maps ||= begin
      light = {}
      dark = {}
      compiled_css.scan(/([^{}]*)\{([^{}]*)\}/).each do |selectors, body|
        list = selectors.split(",").map(&:strip)
        in_light = list.include?(":root")
        in_dark = list.include?("[data-bs-theme=dark]")
        next unless in_light || in_dark

        body.split(";").each do |declaration|
          name, value = declaration.split(":", 2).map(&:strip)
          next unless name&.start_with?("--")

          light[name] = value if in_light
          dark[name] = value
        end
      end
      { light: light, dark: dark }
    end
  end

  # A purpose token (or a #hex) as #rrggbb in a theme, following its var() chain.
  def token_hex(name, theme)
    return name if name.start_with?("#")

    map = token_maps.fetch(theme)
    value = map.fetch(name)
    value = map.fetch(value[/\Avar\((--[\w-]+)\)\z/, 1]) while value.match?(/\Avar\(/)
    value.match?(/\A#\h{3}\z/) ? "##{value.delete('#').chars.map { |c| c * 2 }.join}" : value
  end
end

# Pins the WCAG AA contrast of the theme colours declared in the SCSS variable
# file: 4.5:1 for normal text, 3:1 for large text (bold and at least 14pt, or at
# least 18pt). White on the brand orange is large-text only, so the large-text
# rules that make it bold and big enough are pinned here too. Pure arithmetic,
# no browser.
RSpec.describe "Theme colour contrast" do
  include ThemeTokens

  def styles = Rails.root.join("app/javascript/stylesheets")

  # The Sass colour variables as hex values: each is a palette entry (tokens/_primitives.scss),
  # named directly or through a brand key (tokens/_bootstrap.scss).
  def variables
    @variables ||= begin
      palette = styles.join("tokens/_primitives.scss").read.scan(/^\s*"([\w-]+)":\s*(#\h{6}),/).to_h
      keys = styles.join("tokens/_primitives.scss").read.scan(/^\$mr-([\w-]+)-key:\s*"([\w-]+)";/).to_h
      variables_file.scan(/^\$([\w-]+):\s*mr-palette\((?:"([\w-]+)"|\$mr-([\w-]+)-key)\);/).to_h do |name, key, brand|
        [name, palette.fetch(key || keys.fetch(brand))]
      end
    end
  end

  def variables_file = styles.join("tokens/_bootstrap.scss").read

  def rgb(hex) = hex.delete("#").scan(/../).map { |c| c.hex / 255.0 }

  def luminance(hex)
    r, g, b = rgb(hex).map { |c| c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4 }
    (0.2126 * r) + (0.7152 * g) + (0.0722 * b)
  end

  def ratio(fg, bg)
    hi, lo = [luminance(fg), luminance(bg)].sort.reverse
    (hi + 0.05) / (lo + 0.05)
  end

  # Bootstrap's shade-color(): mix with black.
  def shade(hex, percent)
    "#" + rgb(hex).map { |c| format("%02x", (c * 255 * (1 - (percent / 100.0))).round) }.join
  end

  {
    "white text on primary (buttons, badges, home tile hover), large text" => ["#ffffff", "primary", 3.0],
    "primary text on white (links, .text-primary)" => %w[primary-text #ffffff],
    "primary text on the dark theme page" => %w[primary-text-dark #212529],
    "primary text on the footer (black)" => %w[primary-text-dark #000000],
    "primary text on the dark navbar" => %w[primary-text-dark #000000],
    "muted text on white" => %w[secondary #ffffff],
    "muted text on the tertiary background" => %w[secondary tertiary],
    "white text on secondary (buttons, badges)" => %w[#ffffff secondary],
    "primary text on the dark theme raised surface" => %w[primary-text-dark #2b3035],
    "dark theme muted text on the page" => %w[secondary-text-dark #212529],
    "dark theme muted text on the raised surface" => %w[secondary-text-dark #2b3035],
  }.each do |name, (fg, bg, minimum)|
    minimum ||= 4.5
    it "#{name} is at least #{minimum}:1" do
      colour = ->(key) { key.start_with?("#") ? key : variables.fetch(key) }
      expect(ratio(colour.call(fg), colour.call(bg))).to be >= minimum
    end
  end

  # The same text and surface pairs, on the purpose tokens the pages actually read, per theme.
  # Backgrounds are page colours (white, Bootstrap's dark page and raised surface, the footer's
  # black) or tokens. Large text and focus rings need 3:1, other text 4.5:1.
  DARK_PAGE = "#212529".freeze
  DARK_RAISED = "#2b3035".freeze
  {
    "action text on white" => ["--mr-color-action-text", "#ffffff", :light, 4.5],
    "muted text on white" => ["--mr-color-text-muted", "#ffffff", :light, 4.5],
    "muted text on the tertiary background" => ["--mr-color-text-muted", "#f7f7f7", :light, 4.5],
    "focus ring on white" => ["--mr-color-focus", "#ffffff", :light, 3.0],
    "white text on the action fill (large text)" => ["--mr-color-text-on-action", "--mr-color-action", :light, 3.0],
    "focus ring on the action fill (navbar)" => ["--mr-color-text-inverse", "--mr-color-action", :light, 3.0],
    "focus ring on the footer (black)" => ["--mr-color-text-inverse", "#000000", :light, 3.0],
    "orange text on the footer (black)" => ["--mr-color-action-text-inverse", "#000000", :light, 4.5],
    "dark theme action text on the page" => ["--mr-color-action-text", DARK_PAGE, :dark, 4.5],
    "dark theme action text on the raised surface" => ["--mr-color-action-text", DARK_RAISED, :dark, 4.5],
    "dark theme muted text on the page" => ["--mr-color-text-muted", DARK_PAGE, :dark, 4.5],
    "dark theme muted text on the raised surface" => ["--mr-color-text-muted", DARK_RAISED, :dark, 4.5],
    "dark theme focus ring on the page" => ["--mr-color-focus", DARK_PAGE, :dark, 3.0],
    "white text on the dark theme action fill" => ["--mr-color-text-on-action", "--mr-color-action", :dark, 4.5],
    "orange text on the footer in the dark theme" => ["--mr-color-action-text-inverse", "#000000", :dark, 4.5],
    "inverse text on the inverse surface" => ["--mr-color-text-inverse", "--mr-color-surface-inverse", :light, 4.5],
    "white text on the success fill" => ["--mr-color-text-on-action", "--mr-color-success", :light, 4.5],
    "white text on the danger fill" => ["--mr-color-text-on-action", "--mr-color-danger", :light, 4.5],
    "text on the sunken surface (grey active tab, certification chip)" => ["--mr-color-text", "--mr-color-surface-sunken", :light, 4.5],
    "dark theme text on the sunken surface" => ["--mr-color-text", "--mr-color-surface-sunken", :dark, 4.5],
    "dark theme text on the raised surface" => ["--mr-color-text", "--mr-color-utility-surface-raised", :dark, 4.5],
    "text on white" => ["--mr-color-text", "#ffffff", :light, 4.5],
    "dark theme text on the page" => ["--mr-color-text", DARK_PAGE, :dark, 4.5],
    "muted text on the pale surface (file preview icon)" => ["--mr-color-text-muted", "--mr-color-surface-pale", :light, 4.5],
    "dark theme inverse text on the inverse surface" => ["--mr-color-text-inverse", "--mr-color-surface-inverse", :dark, 4.5],
    "white text on the inverse surface (image remove tag)" => ["--mr-color-text-on-action", "--mr-color-surface-inverse", :light, 4.5],
    "control border on white (non-text, WCAG 1.4.11)" => ["--mr-color-border-control", "#ffffff", :light, 3.0],
    "dark theme control border on the page (non-text)" => ["--mr-color-border-control", DARK_PAGE, :dark, 3.0],
    "info text on the info surface" => ["--mr-color-info-text", "--mr-color-info-surface", :light, 4.5],
    "dark theme info text on the info surface" => ["--mr-color-info-text", "--mr-color-info-surface", :dark, 4.5],
    "warning text on the warning surface" => ["--mr-color-warning-text", "--mr-color-warning-surface", :light, 4.5],
    "dark theme warning text on the warning surface" => ["--mr-color-warning-text", "--mr-color-warning-surface", :dark, 4.5],
    "dark theme white text on the success fill" => ["--mr-color-text-on-action", "--mr-color-success", :dark, 4.5],
    "dark theme white text on the danger fill" => ["--mr-color-text-on-action", "--mr-color-danger", :dark, 4.5],
    "danger text on white" => ["--mr-color-danger-text", "#ffffff", :light, 4.5],
    "danger text on the tertiary background" => ["--mr-color-danger-text", "#f8f9fa", :light, 4.5],
    "dark theme danger text on the page" => ["--mr-color-danger-text", DARK_PAGE, :dark, 4.5],
    "dark theme danger text on the raised surface" => ["--mr-color-danger-text", DARK_RAISED, :dark, 4.5],
    "danger text on its tint (offline chip)" => ["--mr-color-danger-text", "--mr-color-danger-surface", :light, 4.5],
    "dark theme danger text on its tint" => ["--mr-color-danger-text", "--mr-color-danger-surface", :dark, 4.5],
    "danger text on the sunken surface" => ["--mr-color-danger-text", "--mr-color-surface-sunken", :light, 4.5],
    ".text-success on its tint (emphasis shade)" => ["--bs-success-text-emphasis", "--bs-success-bg-subtle", :light, 4.5],
    "dark theme .text-success on its tint" => ["--bs-success-text-emphasis", "--bs-success-bg-subtle", :dark, 4.5],
    "success text on white" =>["--mr-color-success-text", "#ffffff", :light, 4.5],
    "success text on the tertiary background" => ["--mr-color-success-text", "#f8f9fa", :light, 4.5],
    "dark theme success text on the page" => ["--mr-color-success-text", DARK_PAGE, :dark, 4.5],
    "dark theme success text on the raised surface" => ["--mr-color-success-text", DARK_RAISED, :dark, 4.5],
    "success text on its tint (online chip)" => ["--mr-color-success-text", "--mr-color-success-surface", :light, 4.5],
    "dark theme success text on its tint" => ["--mr-color-success-text", "--mr-color-success-surface", :dark, 4.5],
    "dark theme info colour on the page (non-text)" => ["--mr-color-info", DARK_PAGE, :dark, 3.0],
    "dark theme warning colour on the page (non-text)" => ["--mr-color-warning", DARK_PAGE, :dark, 3.0],
    "text on the surface (help headings and body text)" => ["--mr-color-text", "--mr-color-surface", :light, 4.5],
    "dark theme text on the surface" => ["--mr-color-text", "--mr-color-surface", :dark, 4.5],
    "muted text on the surface (help side list)" => ["--mr-color-text-muted", "--mr-color-surface", :light, 4.5],
    "dark theme muted text on the surface" => ["--mr-color-text-muted", "--mr-color-surface", :dark, 4.5],
    "action text on the surface (help links)" => ["--mr-color-action-text", "--mr-color-surface", :light, 4.5],
    "dark theme action text on the surface" => ["--mr-color-action-text", "--mr-color-surface", :dark, 4.5],
    "action text on the tertiary background (settings menu and upload label hover)" =>
      ["--mr-color-action-text", "#f8f9fa", :light, 4.5]
  }.each do |name, (foreground, background, theme, minimum)|
    it "token: #{name} is at least #{minimum}:1" do
      expect(ratio(token_hex(foreground, theme), token_hex(background, theme))).to be >= minimum
    end
  end

  it "gives the purpose tokens the same colours as the Sass variables Bootstrap reads" do
    {
      ["--mr-color-action", :light] => "primary", ["--mr-color-action-text", :light] => "primary-text",
      ["--mr-color-text-muted", :light] => "secondary", ["--mr-color-action", :dark] => "primary-dark",
      ["--mr-color-action-text", :dark] => "primary-text-dark", ["--mr-color-text-muted", :dark] => "secondary-text-dark",
      ["--mr-color-action-text-inverse", :light] => "primary-text-dark"
    }.each do |(token, theme), variable|
      expect(token_hex(token, theme)).to eq(variables.fetch(variable)), "#{token} (#{theme}) differs from $#{variable}"
    end
  end

  it "keeps white text readable on the button hover and active shades of primary" do
    [15, 20].each { |amount| expect(ratio("#ffffff", shade(variables.fetch("primary"), amount))).to be >= 4.5 }
  end

  it "fills the volunteer buttons with the primary hover shade when hovered, white text at 4.5:1 or more" do
    hover = shade(variables.fetch("primary"), 15)
    [".btn-ceed:hover", ".btn-outline-ceed:hover"].each do |selector|
      expect(css_declarations(selector)).to include("background-color" => hover, "border-color" => hover)
    end
    expect(ratio("#ffffff", hover)).to be >= 4.5
  end

  it "draws the home tile hover in the brand orange with text that counts as large" do
    expect(compiled_css).to match(/\.platform-item \.overlay:active\{[^}]*background:\s*#e24829/)
    expect(compiled_css).to match(/font-size:\s*1\.75rem;\s*font-weight:\s*lighter/)
    expect(compiled_css).to match(/@media \(width<=575\.98px\)\{[^{]*\.overlay\{font-size:\s*1\.25rem;\s*font-weight:\s*700\}/)
    expect(ratio("#ffffff", variables.fetch("primary"))).to be >= 3.0
  end

  it "keeps the brand orange" do
    expect(variables.fetch("primary")).to eq("#e24829")
  end

  it "makes white text on the orange fill bold and at least 14pt" do
    size = variables_file[/^\$large-text-size:\s*([\d.]+)rem;/, 1].to_f * 16
    expect(size).to be >= 18.66
    navbar = ':root:not([data-bs-theme=dark]) .navbar:not(.navbar-staff) .nav-link'
    {
      navbar => { "font-weight" => "700", "font-size" => "1.167rem" },
      ".btn:is(.btn-primary,.btn-outline-primary)" => { "--bs-btn-font-weight" => "700" },
      ".btn:is(.btn-primary,.btn-outline-primary):not(.btn-lg)" => { "--bs-btn-font-size" => "1.167rem" },
      ".badge:is(.bg-primary,.text-bg-primary)" => { "font-weight" => "700", "font-size" => "1.167rem" },
      ".fc .fc-button-primary" => { "font-weight" => "700", "font-size" => "1.167rem" },
      ".nav-pills" => { "--bs-nav-link-font-weight" => "600" },
      ".nav-pills .nav-link" => { "font-size" => "1.167rem" },
      ".nav-pills .nav-link.active" => { "--bs-nav-link-font-weight" => "700" },
      ".nav-pills .show>.nav-link" => { "--bs-nav-link-font-weight" => "700" }
    }.each do |selector, expected|
      expect(css_declarations(selector)).to include(expected), "#{selector} lacks #{expected}"
    end
    expect(css_declarations(".nav-link")).to include("font-weight" => "var(--bs-nav-link-font-weight)")
  end

  # A font-weight utility is !important and would beat the bold active pill.
  it "leaves the weight of pill tab links to the stylesheet" do
    files = PillWeightScan.pill_files
    expect(files).not_to be_empty
    expect(files.flat_map { |path| PillWeightScan.weighted_links(path) }).to eq([])
  end

  it "leaves large buttons at their own size and small buttons at their own height" do
    expect(compiled_css).not_to match(/\.btn-lg:is\(\.btn-primary/)
    expect(css_declarations(".btn-lg")).to include("--bs-btn-font-size" => "1.25rem")
    expect(css_declarations(".btn-sm:is(.btn-primary,.btn-outline-primary)")).to include("--bs-btn-line-height" => "1.125")
    expect(css_declarations(".input-group-sm>.btn:is(.btn-primary,.btn-outline-primary)")).to include("font-size" => "1.167rem", "line-height" => "1.125")
  end

  it "wraps the calendar toolbar on phones so its larger buttons stay on screen" do
    expect(compiled_css).to match(/@media \(width<=575\.98px\)\{\.fc \.fc-header-toolbar\{[^}]*flex-wrap:\s*wrap/)
  end

  it "draws outline buttons in the darker text orange at rest" do
    expect(css_declarations(".btn.btn-outline-primary")).to include("--bs-btn-color" => "var(--mr-color-action-text)")
  end

  it "expands the main navbar from 1200px and shows some items as icons up to 1600px" do
    header = Rails.root.join("app/views/layouts/_header.html.erb").read
    expect(header).to include("navbar-expand-xl")
    expect(compiled_css).to match(
      /@media \(width>=1200px\) and \(width<=1599\.98px\)\{\.navbar \.navbar-compact-label\{clip:\s*rect\(0, 0, 0, 0\)/
    )
  end
end

RSpec.describe "Dark theme overrides" do
  include ThemeTokens

  let(:application) { Rails.root.join("app/javascript/entrypoints/application.scss").read }
  let(:dark_block) { application[/\[data-bs-theme="dark"\] \{\n  --bs-primary-text-emphasis:.*?\n\}\n/m] }

  def rule(selector)
    dark_block[/^  #{Regexp.escape(selector)} \{\n(.*?)^  \}/m, 1] || raise("no #{selector} rule in the dark block")
  end

  it "sets the text tokens to the light shades" do
    expect(token_hex("--mr-color-action-text", :dark)).to eq("#ff6b4a")
    expect(token_hex("--mr-color-text-muted", :dark)).to eq("#a0a0a0")
    expect(dark_block).to match(/^  --bs-primary-text-emphasis: var\(--mr-color-action-text\);/)
  end

  it "uses the light shades for each outline button" do
    expect(rule(".btn-outline-primary")).to match(/--bs-btn-color: var\(--mr-color-action-text\);.*--bs-btn-border-color: var\(--mr-color-action-text\);/m)
    expect(rule(".btn-outline-secondary")).to match(/--bs-btn-color: var\(--mr-color-text-muted\);.*--bs-btn-border-color: var\(--mr-color-text-muted\);/m)
  end

  it "sets both link-primary states and keeps disabled dropdown items disabled" do
    expect(rule(".link-primary")).to match(/color: var\(--mr-color-action-text\) !important;.*&:hover,.*color: #\{tint-color/m)
    dropdown = application[/^\[data-bs-theme="dark"\] \.dropdown-item \{\n(.*?)^\}/m, 1]
    expect(dropdown).to match(/&:disabled \{\n\s+color: var\(--bs-dropdown-link-disabled-color\)/)
  end
end

RSpec.describe PillWeightScan do
  def weighted_erb(source) = described_class.weighted(source, erb: true)

  it "finds a weight utility beside nav-link in every form of class list" do
    [
      %(<button class="nav-link fw-semibold">),
      %(<button class="nav-link <%= "active" if x %> fw-bold">),
      %(<%= link_to "a", b, class: "nav-link \#{"active" if x} fw-bold" %>),
      %(<%= link_to "a", b, class: %w[nav-link fw-bold] %>),
      %(<%= link_to "a", b, class: ["nav-link", "fw-bold"] %>),
      %(<%= tag.button "a", class: class_names("nav-link", "fw-bold" => x) %>),
      %(<%= link_to "a",\n  b,\n  class: "fw-bold nav-link" %>)
    ].each { |source| expect(weighted_erb(source)).not_to be_empty, source }
  end

  it "reads a Ruby helper call over several lines as one expression" do
    ruby = %(def pill\n  tag.button("a",\n    class: %w[nav-link fw-bold])\nend\n)
    expect(described_class.weighted(ruby, erb: false)).not_to be_empty
  end

  it "leaves nav-link alone in its own tag and similar class names" do
    erb = %(<li class="fw-bold"><button class="nav-link active">a</button></li><a class="nav-link-x fw-bold">)
    expect(weighted_erb(erb)).to eq([])
  end
end
