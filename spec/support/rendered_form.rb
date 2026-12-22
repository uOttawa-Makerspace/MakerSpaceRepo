# frozen_string_literal: true

# A form of a rendered page, sent as a browser would send it: the fields and values the page holds,
# the POST with its _method, and no field a browser would leave out. The page is read with the HTML5
# parser, so a form written inside another one is dropped and its fields go to the outer form, as in
# a browser.
#
# In a request spec, after a GET:
#
#   submit_rendered_form("form.new_training", "training[name_en]" => "Soldering")
module RenderedForm
  NOT_SENT = %w[submit button image reset].freeze

  # A parsed <form> and the fields it owns.
  class Form
    attr_reader :node, :controls

    def initialize(node, controls)
      @node = node
      @controls = controls
    end

    def self.all(doc)
      owned = doc.css("input, select, textarea, button").group_by { |control| owner(doc, control) }
      doc.css("form").map { |node| new(node, owned.fetch(node, [])) }
    end

    def self.owner(doc, control)
      return doc.css("form").find { |form| form["id"] == control["form"] } if control["form"]

      control.ancestors("form").first || table_owner(control)
    end

    # A <form> written between table rows or cells is left empty by the HTML parser, but a browser
    # still gives it the fields that follow. Here: those in the same table part, up to the next form.
    def self.table_owner(control)
      control.xpath("ancestor-or-self::*/preceding-sibling::form[not(*)]" \
                    "[parent::table or parent::thead or parent::tbody or parent::tfoot or parent::tr]").last
    end

    def method
      return "get" unless node["method"].to_s.casecmp?("post")

      override = controls.reverse.find { |control| control["name"] == "_method" }
      override ? override["value"].downcase : "post"
    end

    # [[name, value], ...]. A block gives a value to each empty field a person could type in.
    def pairs(&fill)
      fields = controls.select { |control| sent?(control) }
      radios, others = fields.partition { |control| control["type"] == "radio" }
      others.flat_map { |control| pairs_of(control, &fill) } + radio_pairs(radios, &fill)
    end

    def buttons
      controls.select { |control| submit_button?(control) }
    end

    private

    def sent?(control)
      return false if control["name"].to_s.empty? || control.name == "button" || NOT_SENT.include?(control["type"])

      !disabled?(control) && control.ancestors("template").empty?
    end

    def disabled?(control)
      control.key?("disabled") || control.ancestors("fieldset").any? { |set| set.key?("disabled") }
    end

    def submit_button?(control)
      return control["type"].nil? || control["type"] == "submit" if control.name == "button"

      %w[submit image].include?(control["type"])
    end

    def pairs_of(control, &fill)
      case control["type"] || control.name
      when "checkbox" then ticked(control, &fill)
      when "select" then selected(control, &fill).map { |option| [control["name"], value_of(option)] }
      else [[control["name"], typed(control, &fill)]]
      end
    end

    # With a block, a box with no hidden field of its name is ticked too: unticked it sends nothing,
    # and a misnamed one would not be seen.
    def ticked(box, &fill)
      box.key?("checked") || (fill && lone?(box)) ? [pair_of(box)] : []
    end

    def lone?(box)
      controls.none? { |control| control["type"] == "hidden" && control["name"] == box["name"] }
    end

    def pair_of(box)
      [box["name"], box["value"] || "on"]
    end

    # A group of radios sends the checked one; with a block, the first when none is checked.
    def radio_pairs(radios, &fill)
      groups = radios.group_by { |control| control["name"] }.values
      groups.filter_map { |group| picked_radio(group, &fill) }.map { |radio| pair_of(radio) }
    end

    def picked_radio(group, &fill)
      checked = group.find { |control| control.key?("checked") }
      checked || (fill && group.first)
    end

    # What a select sends; with a block, its first option with a value when nothing is chosen.
    def selected(select, &fill)
      options = select.css("option").reject { |option| option.key?("disabled") }
      chosen = shown_as_chosen(select, options)
      return chosen unless fill && chosen.all? { |option| value_of(option).empty? }

      options.reject { |option| value_of(option).empty? }.first(1).presence || chosen
    end

    def shown_as_chosen(select, options)
      chosen = options.select { |option| option.key?("selected") }
      chosen.empty? && !select.key?("multiple") ? options.first(1) : chosen
    end

    def value_of(option)
      option["value"] || option.text
    end

    def typed(control, &fill)
      value = control.name == "textarea" ? control.text : control["value"].to_s
      return value unless fill && value.empty? && control["type"] != "hidden"

      fill.call(control).to_s
    end
  end

  # Sends the form matching `css` on the page just fetched, with `values` typed into its fields.
  def submit_rendered_form(css, values = {})
    form = rendered_form(css)
    post form.node["action"], params: URI.encode_www_form(typed_into(form, values)),
                              headers: { "CONTENT_TYPE" => "application/x-www-form-urlencoded" }
  end

  private

  def rendered_form(css)
    form = Form.all(Nokogiri::HTML5(response.body)).find { |candidate| candidate.node.matches?(css) }
    expect(form).to be_present, "no form matches #{css} on #{request.fullpath}"
    form
  end

  # The form's pairs with `values` in place of what its fields held; every name must be one of them.
  def typed_into(form, values)
    pairs = form.pairs
    expect(pairs.map(&:first)).to include(*values.keys)
    pairs.map { |name, value| [name, values.fetch(name, value)] }
  end
end

RSpec.configure { |config| config.include RenderedForm, type: :request }
