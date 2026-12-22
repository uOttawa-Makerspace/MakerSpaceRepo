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

      control.ancestors("form").first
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
      when "checkbox" then control.key?("checked") ? [[control["name"], control["value"] || "on"]] : []
      when "select" then selected(control, &fill).map { |option| [control["name"], option["value"] || option.text] }
      else [[control["name"], typed(control, &fill)]]
      end
    end

    # A group of radios sends the checked one; with a block, the first when none is checked.
    def radio_pairs(radios, &fill)
      radios.group_by { |control| control["name"] }.filter_map do |name, group|
        picked = group.find { |control| control.key?("checked") } || (group.first if fill)
        [name, picked["value"] || "on"] if picked
      end
    end

    def selected(select, &fill)
      options = select.css("option").reject { |option| option.key?("disabled") }
      chosen = options.select { |option| option.key?("selected") }
      chosen = options.first(1) if chosen.empty? && !select.key?("multiple")
      return chosen unless fill && chosen.all? { |option| (option["value"] || option.text).empty? }

      options.reject { |option| (option["value"] || option.text).empty? }.first(1).presence || chosen
    end

    def typed(control, &fill)
      value = control.name == "textarea" ? control.text : control["value"].to_s
      return value unless fill && value.empty? && control["type"] != "hidden"

      fill.call(control).to_s
    end
  end

  # Sends the form matching `css` on the page just fetched, with `values` typed into its fields.
  def submit_rendered_form(css, values = {})
    doc = Nokogiri::HTML5(response.body)
    form = Form.all(doc).find { |candidate| candidate.node.matches?(css) }
    expect(form).to be_present, "no form matches #{css} on #{request.fullpath}"
    pairs = form.pairs
    expect(pairs.map(&:first)).to include(*values.keys)
    pairs = pairs.map { |name, value| [name, values.fetch(name, value)] }
    post form.node["action"], params: URI.encode_www_form(pairs),
                              headers: { "CONTENT_TYPE" => "application/x-www-form-urlencoded" }
  end
end

RSpec.configure { |config| config.include RenderedForm, type: :request }
