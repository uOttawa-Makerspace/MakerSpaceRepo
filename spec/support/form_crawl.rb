# frozen_string_literal: true

# Sends every form of every page the page crawl reaches, as a browser would with the empty fields
# filled in, and reports what went wrong: a field the server did not use, a form inside a form, an
# answer of 500 or above. See spec/requests/page_forms_spec.rb.
module FormCrawl
  Finding = Struct.new(:kind, :action, :field, :page, :detail, keyword_init: true) do
    def key = [kind, action, field]
  end

  # A form as it will be sent: where it was found, where it goes and the button that sends it.
  Target = Struct.new(:page, :form, :action, :button, keyword_init: true)

  class Run
    attr_reader :findings, :forms, :world

    # session: the running request spec. user: nil (guest), :owner or a User.
    def initialize(session, user)
      @session = session
      @user = user
      @findings = []
      @forms = Set.new
    end

    def call
      @world = World.build(@session, @user)
      @user = @world.records[:target] if @user == :owner
      walk(World.pages(@world))
      self
    end

    private

    def walk(pages)
      sign_in
      signed_in = @session.cookies.dup
      pages.each do |page|
        browse_with(signed_in)
        visit_and_submit(page)
      end
    end

    # Everything a request writes is undone before the next one.
    def undone
      ActiveRecord::Base.transaction(requires_new: true, joinable: false) do
        yield
        raise ActiveRecord::Rollback
      end
    end

    def sign_in
      @session.reset!
      return unless @user

      @session.post @session.login_authentication_path,
                    params: { username_email: @user.username, password: PageCrawl::PASSWORD }
      raise "could not sign in #{@user.username}" unless @session.response.redirect?
    end

    # Puts the browser's cookies (its session) back to what they were.
    def browse_with(cookies)
      @session.integration_session.send(:_mock_session).cookie_jar = cookies.dup
    end

    def visit_and_submit((page, path, options))
      undone do
        document = fetch(path, options)
        next unless document

        report_nested_forms(page, document)
        submit_each(new_forms(page, path, document), @session.request.original_url)
      end
    rescue StandardError => e
      add(:error, "GET #{page}", nil, page, "#{e.class}: #{e.message.lines.first}")
    end

    # The page at `path`, or nil when it is not HTML.
    def fetch(path, options)
      @session.get path, **options
      return unless @session.response.media_type.to_s.include?("html")

      Nokogiri::HTML5(@session.response.body, max_errors: 0, max_tree_depth: 2000)
    end

    # The forms of the page not met on an earlier one, one per button.
    def new_forms(page, path, document)
      RenderedForm::Form.all(document).flat_map do |form|
        action = action_of(form, path)
        next [] unless action

        buttons = form.buttons.uniq { |button| [button["name"], button["value"]] }.first(4).presence || [nil]
        buttons.filter_map do |button|
          target = Target.new(page: page, form: form, action: action, button: button)
          target if @forms.add?(signature_of(form, action, button))
        end
      end
    end

    # Each submit starts from the page as it was just fetched: same data, same session.
    def submit_each(targets, referer)
      fetched = @session.cookies.dup
      targets.each do |target|
        browse_with(fetched)
        undone { Submit.new(@session, @world, target, referer).call { |*finding| add(*finding) } }
      end
    end

    # [method, "controller#action", path], or nil for a form that goes nowhere on this app: an
    # outside address, or one a script fills in (no action of its own).
    def action_of(form, page_path)
      path = (form.node["action"].presence || page_path).sub(%r{\Ahttps?://www\.example\.com}, "")
      return if path.start_with?("#", "http", "javascript", "mailto", "//")

      route = Rails.application.routes.recognize_path(path[/\A[^?#]*/], method: form.method)
      return if script_target?(route, path, page_path)

      [form.method, "#{route[:controller]}##{route[:action]}", path[/\A[^#]*/]]
    rescue ActionController::RoutingError
      [form.method, "no route", path]
    end

    # A form without an action posts to the page it is on, which only a repository page answers.
    def script_target?(route, path, page_path)
      route[:controller] == "repositories" && path[/\A[^?]*/] == page_path[/\A[^?]*/] &&
        !page_path.match?(%r{\A/[^/]+/\d+(/edit)?\z})
    end

    def signature_of(form, action, button)
      names = form.controls.filter_map { |control| control["name"]&.gsub(/\d+/, "N") }.uniq.sort
      [action[0], action[1], names, button && [button["name"], button["value"]&.gsub(/\d+/, "N")]]
    end

    def report_nested_forms(page, document)
      source = @session.response.body.gsub(%r{<script\b.*?</script>}m, "").gsub(/<!--.*?-->/m, "")
      return if source.scan(%r{<form(?=[\s>/])}i).size == document.css("form").size

      add(:nested, "GET #{page}", nil, page, nil)
    end

    def add(kind, action, field, page, detail)
      finding = Finding.new(kind: kind, action: action, field: field, page: page, detail: detail)
      @findings << finding unless @findings.any? { |known| known.key == finding.key }
    end
  end
end
