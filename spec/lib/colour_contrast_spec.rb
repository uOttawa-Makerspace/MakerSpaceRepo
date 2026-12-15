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
  ERB_UNITS = /<[a-zA-Z](?:<%.*?%>|[^<>])*>|<%.*?%>/m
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

# Pins the WCAG AA contrast of the theme colours declared in the SCSS variable
# file: 4.5:1 for normal text, 3:1 for large text (bold and at least 14pt, or at
# least 18pt). White on the brand orange is large-text only, so the large-text
# rules that make it bold and big enough are pinned here too. Pure arithmetic,
# no browser.
RSpec.describe "Theme colour contrast" do
  def styles = Rails.root.join("app/javascript/stylesheets")

  # The Sass colour variables as hex values: each is a palette entry (tokens/_primitives.scss)
  # named in tokens/_bootstrap.scss.
  def variables
    @variables ||= begin
      palette = styles.join("tokens/_primitives.scss").read.scan(/^\s*"([\w-]+)":\s*(#\h{6}),/).to_h
      variables_file.scan(/^\$([\w-]+):\s*mr-palette\("([\w-]+)"\);/).to_h { |name, key| [name, palette.fetch(key)] }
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
    "secondary text on white" => %w[secondary #ffffff],
    "secondary text on the tertiary background" => %w[secondary tertiary],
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

  it "keeps white text readable on the button hover and active shades of primary" do
    [15, 20].each { |amount| expect(ratio("#ffffff", shade(variables.fetch("primary"), amount))).to be >= 4.5 }
  end

  it "keeps white text on the volunteer button hover colour at large-text contrast" do
    amount = styles.join("volunteers.scss").read[/^\$ceed-orange-hover:\s*shade-color\(\$primary,\s*(\d+)%\);/, 1]
    expect(amount).to be_present
    expect(ratio("#ffffff", shade(variables.fetch("primary"), amount.to_i))).to be >= 3.0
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
  let(:application) { Rails.root.join("app/javascript/entrypoints/application.scss").read }
  let(:themes) { Rails.root.join("app/javascript/stylesheets/tokens/_themes.scss").read }
  let(:dark_block) { application[/\[data-bs-theme="dark"\] \{\n  --bs-primary-text-emphasis:.*?\n\}\n/m] }

  def rule(selector)
    dark_block[/^  #{Regexp.escape(selector)} \{\n(.*?)^  \}/m, 1] || raise("no #{selector} rule in the dark block")
  end

  it "sets the text tokens to the light shades" do
    expect(themes).to match(/^  --mr-color-action-text: var\(--mr-orange-364\);/)
    expect(themes).to match(/^  --mr-color-text-secondary: var\(--mr-grey-341\);/)
    expect(dark_block).to match(/^  --bs-primary-text-emphasis: var\(--mr-color-action-text\);/)
  end

  it "uses the light shades for each outline button" do
    expect(rule(".btn-outline-primary")).to match(/--bs-btn-color: var\(--mr-color-action-text\);.*--bs-btn-border-color: var\(--mr-color-action-text\);/m)
    expect(rule(".btn-outline-secondary")).to match(/--bs-btn-color: var\(--mr-color-text-secondary\);.*--bs-btn-border-color: var\(--mr-color-text-secondary\);/m)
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
