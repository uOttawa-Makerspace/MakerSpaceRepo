# frozen_string_literal: true

require "rails_helper"

# Accessibility baseline: a skip link in every layout, an accessible name on
# every form control of the key pages, and a shared keyboard focus ring.
# Tagged for no mutant subject: it pins markup and stylesheets, not a Ruby method, and its page
# sweeps would only slow the runs of every controller it visits.
RSpec.describe "Accessibility baseline", type: :request, mutant_expression: [] do
  before do
    create(:booking_status, :pending)
    create(:booking_status, :approved)
    create(:booking_status, :rejected)
  end

  def log_in!(user)
    post login_authentication_path, params: { username_email: user.username, password: "asa32A353#" }
    expect(response).to redirect_to(root_path)
  end

  # Every aria-label (in any Ruby or HTML spelling) whose value still holds literal words once ERB output and string
  # interpolation are removed, so a name built only from t(...) or a variable passes.
  def literal_accessible_names(source)
    ruby_value = /(["'])((?>\#\{[^}]*\}|(?!\1).)*+)\1/m
    forms = [
      /aria:\s*\{[^{}]*?\blabel:\s*#{ruby_value}/m,
      /["']aria-label["']\s*(?::|=>)\s*#{ruby_value}/
    ]
    found = forms.flat_map { |form| source.scan(form).map { |_quote, value| value.gsub(/\#\{[^}]*\}/, "") } }
    found += source.scan(/\baria-label="([^"]*)"/).flatten.map { |value| value.gsub(/<%.*?%>/m, "") }
    found.grep(/\p{L}/)
  end

  def stylesheet_files
    Dir[Rails.root.join("app/javascript/{stylesheets,entrypoints}/**/*.scss")]
  end

  describe "skip link" do
    def expect_skip_link_first_and_target_present
      doc = Nokogiri::HTML(response.body)
      first_link = doc.at_css("body a[href], body button, body input, body select, body textarea")
      expect(first_link["class"]).to include("skip-link")
      expect(first_link["href"]).to eq("#main-content")
      expect(first_link.text).to eq(I18n.t("navbar.skip_to_content"))
      expect(doc.css("main#main-content[tabindex='-1']").size).to eq(1)
    end

    {
      "application" => -> { get root_path },
      "license" => -> { get licenses_cca_path },
      "getting_started" => -> { get getting_started_sua_path }
    }.each do |layout, request|
      it "is the first focusable element of the #{layout} layout and targets main" do
        instance_exec(&request)
        expect(response).to have_http_status(:ok)
        expect_skip_link_first_and_target_present
      end
    end

    it "is present in the admin, staff and settings layouts" do
      admin = create(:user, :admin, booking_approval: true)
      log_in!(admin)
      [admin_calendar_index_path, printers_path, settings_profile_path].each do |path|
        get path
        expect(response).to have_http_status(:ok), path
        expect_skip_link_first_and_target_present
      end
    end

    it "is translated to French" do
      get root_path(locale: "fr")
      expect(response.body).to include("Passer au contenu principal")
    end
  end

  describe "form control names" do
    it "names the sign-in, modal sign-in, password reset and search fields for guests" do
      %i[root_path login_path forgot_password_path explore_path].each do |helper|
        get send(helper)
        expect(unnamed_fields(response.body)).to be_empty, helper.to_s
      end
    end

    it "names the sign-up fields" do
      get new_user_path
      expect(unnamed_fields(response.body)).to be_empty
    end

    it "names the calendar, locker and user admin fields" do
      log_in!(create(:user, :admin, booking_approval: true))
      [admin_calendar_index_path, lockers_path, admin_users_path, admin_spaces_path].each do |path|
        get path
        expect(response).to have_http_status(:ok), path
        expect(unnamed_fields(response.body)).to be_empty, path
      end
    end

    it "names the key request, key, space, printer, staff dashboard and training session selects" do
      space = create(:space)
      log_in!(create(:user, :admin, booking_approval: true))
      pages = {
        new_key_request_path => %w[space-select supervisor-select],
        new_admin_key_path => %w[space-select supervisor-select],
        edit_admin_space_path(space) => %w[space-manager-select auto_approve_hours max_hours max_weekly_hours keycode admin_input],
        printers_path => %w[remove_printer printer_number],
        staff_printers_printers_path => %w[options],
        staff_dashboard_index_path => %w[set_space_id user_dashboard_select],
        new_staff_training_session_path(space_id: space.id) => %w[set_space_id training_id level course]
      }
      unnamed = pages.to_h do |path, ids|
        get path
        expect(response).to have_http_status(:ok), path
        [path, unnamed_fields(response.body).filter_map { |field| field[/id="([^"]*)"/, 1] } & ids]
      end
      expect(unnamed.reject { |_path, ids| ids.empty? }).to eq({})
    end

    it "gives the Tom Select backed selects their own label, since the widget moves the label to its search box" do
      log_in!(create(:user, :admin, booking_approval: true))
      get new_key_request_path
      doc = Nokogiri::HTML(response.body)
      expect(doc.css("select#space-select, select#supervisor-select").map { |el| el["aria-label"] }).to eq(%w[Space Supervisor])
    end

    it "translates the names given to selects and fields" do
      log_in!(create(:user, :admin, booking_approval: true))
      get new_key_request_path(locale: "fr")
      labels = Nokogiri::HTML(response.body).css("select#space-select, select#supervisor-select").pluck("aria-label")
      expect(labels).to eq(%w[Espace Superviseur])
    end

    it "translates the navbar toggler and the user list link names" do
      get root_path(locale: "fr")
      expect(Nokogiri::HTML(response.body).css("button.navbar-toggler").pluck("aria-label")).to include("Basculer la navigation")
      log_in!(create(:user, :admin))
      get admin_users_path(locale: "fr")
      doc = Nokogiri::HTML(response.body)
      expect(doc.css("td.link-table a[aria-label]").pluck("aria-label")).to all(eq("Voir l’utilisateur")).and(be_present)
    end

    it "keeps literal English aria-labels out of the views" do
      offenders = Dir[Rails.root.join("app/views/**/*.erb")].flat_map do |file|
        literal_accessible_names(File.read(file)).map { |tag| "#{file.delete_prefix("#{Rails.root}/")}: #{tag}" }
      end
      expect(offenders).to be_empty
    end

    it "recognises every literal form of an accessible name and lets translated ones through" do
      literal = [
        %(aria: { label: 'Close' }),
        %(aria: { label: "Select \#{user.username}", hidden: true }),
        %(aria: {\n  expanded: false,\n  label: 'Close'\n}),
        %('aria-label': 'Select all'),
        %('aria-label' => "Confirm, total \#{total} CC"),
        %(aria-label="Toggle navigation"),
        %(aria-label="Image <%= i + 1 %>")
      ]
      translated = [
        %(aria: { label: t('common.close') }),
        %(aria: { label: "\#{t('common.names.select')} \#{user.username}" }),
        %('aria-label': t('common.close')),
        %('aria-label': Repository.human_attribute_name(:description)),
        %(aria-label="<%= t('common.close') %>"),
        %(aria-label="<%= t('common.names.image', number: i + 1) %>"),
        %(aria: { label: subskill.to_s })
      ]
      expect(literal.reject { |source| literal_accessible_names(source).any? }).to eq([])
      expect(translated.select { |source| literal_accessible_names(source).any? }).to eq([])
    end

    it "gives the login modal its own field ids so labels do not clash with the sign-in page" do
      get login_path
      ids = Nokogiri::HTML(response.body).css("input[id]").pluck("id")
      expect(ids.tally.select { |_id, count| count > 1 }).to be_empty
    end
  end

  describe "link and button names" do
    it "names the icon-only buttons on the home page, staff dashboard and volunteer hours" do
      get root_path
      expect(unnamed_controls(Nokogiri::HTML(response.body).at_css("main").to_html)).to be_empty
    end

    it "names the footer social links in English and French" do
      get root_path
      footer = Nokogiri::HTML(response.body).at_css("footer").to_html
      expect(unnamed_controls(footer)).to be_empty
      expect(Nokogiri::HTML(footer).css("a[aria-label]").pluck("aria-label")).to eq(%w[Facebook Instagram LinkedIn])
    end
  end

  describe "markup structure" do
    it "names the cart link by its visible count" do
      log_in!(create(:user))
      get learning_area_index_path
      cart = Nokogiri::HTML(response.body).at_css("a[href='#{carts_path}']")
      expect(cart["aria-label"]).to be_nil
      expect(cart.text.squish).to eq("Cart 0")
    end

    it "keeps list items inside lists on the home page" do
      log_in!(create(:user))
      get root_path
      expect(Nokogiri::HTML(response.body).css("ul > :not(li), ol > :not(li)").map(&:name)).to be_empty
    end

    it "uses a division, not a list, for the learning area index links" do
      log_in!(create(:user))
      get learning_area_index_path
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).css("ul.list-group")).to be_empty
    end
  end

  describe "close buttons" do
    it "names the close button of a flash message in English and French" do
      post login_authentication_path, params: { username_email: "nobody", password: "wrong" }
      doc = Nokogiri::HTML(response.body)
      expect(doc.css(".alert .btn-close").pluck("aria-label")).to eq(["Close"])
      expect(unnamed_controls(doc.at_css(".alert").to_html)).to be_empty

      get root_path(locale: "fr")
      expect(I18n.t("common.close", locale: :fr)).to eq("Fermer")
    end

    it "gives every close button in the views a localized label" do
      offenders = Dir[Rails.root.join("app/views/**/*.erb")].flat_map do |file|
        File.read(file).scan(/^.*btn-close.*$/).reject { |tag| tag.include?("common.close") }.map { |tag| "#{File.basename(file)}: #{tag}" }
      end
      expect(offenders).to be_empty
    end
  end

  describe "focus ring" do
    it "has no stylesheet rule that removes the outline" do
      offenders = stylesheet_files.select { |f| File.read(f).match?(/outline:\s*(none|0)\s*[;}]/) }
      expect(offenders.map { |f| File.basename(f) }).to eq(["accessibility.scss"])
      expect(File.read(Rails.root.join("app/javascript/stylesheets/accessibility.scss")).scan(/outline:\s*(?:none|0)/).size).to eq(1)
    end

    it "draws a solid :focus-visible outline from one shared rule" do
      css = File.read(Rails.root.join("app/javascript/stylesheets/accessibility.scss"))
      expect(css).to match(/:focus-visible:not\(\[tabindex="-1"\]\)\s*\{\s*outline:\s*3px solid var\(--focus-ring-color\)/)
      expect(File.read(Rails.root.join("app/javascript/entrypoints/application.scss"))).not_to match(/^:focus\s*\{/)
      expect(File.read(Rails.root.join("app/javascript/entrypoints/application.scss"))).to include('@import "../stylesheets/accessibility"')
    end
  end
end
