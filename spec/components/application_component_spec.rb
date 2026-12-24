# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApplicationComponent, type: :component do
  before do
    stub_const("MergingComponent", Class.new(described_class) do
      def call
        tag.p("x", **html_attributes(class: "own", role: "note", data: { kind: "own" }, aria: { live: "polite" }))
      end
    end)

    stub_const("ScriptedComponent", Class.new(described_class) do
      def call
        tag.p("x", **html_attributes(data: { controller: "own", action: "click->own#go", table_scroll_name_value: "own",
                                             "kind-of" => "own", unset: nil },
                                     aria: { labelledby: "own" }))
      end
    end)
  end

  def drawn(**attributes)
    render_inline(MergingComponent.new(**attributes))
    page.find("p")
  end

  it "writes the component's own attributes and no others when the page passes none" do
    expect(drawn.native.attributes.keys).to contain_exactly("class", "role", "data-kind", "aria-live")
  end

  it "passes on each allowed attribute" do
    element = drawn(id: "a", title: "b", tabindex: 0, target: "_blank", rel: "noopener",
                    data: { action: "go" }, aria: { label: "c" })

    expect(%w[id title tabindex target rel data-action aria-label].map { |name| element[name] })
      .to eq(["a", "b", "0", "_blank", "noopener", "go", "c"])
  end

  it "joins the classes, its own first, from a string or a list" do
    expect(drawn(class: "ms-1 mt-2")[:class]).to eq("own ms-1 mt-2")
    expect(drawn(class: ["ms-1", nil, "d-none"])[:class]).to eq("own ms-1 d-none")
  end

  it "never loses its own role, data or aria to the page's" do
    element = drawn(role: "alert", data: { "kind" => "page", other: "kept" }, aria: { live: "off", busy: true })

    expect(%w[role data-kind data-other aria-live aria-busy].map { |name| element[name] })
      .to eq(["note", "own", "kept", "polite", "true"])
  end

  def scripted(**attributes)
    render_inline(ScriptedComponent.new(**attributes))
    page.find("p").native
  end

  it "writes one attribute for two spellings of a key, with the component's value" do
    element = scripted(data: { "table-scroll-name-value" => "page", kind_of: "page" },
                       aria: { "labelledby" => "page" })

    expect(element.attributes.transform_values(&:value))
      .to include("data-table-scroll-name-value" => "own", "data-kind-of" => "own", "aria-labelledby" => "own")
    expect(rendered_content.scan(/data-table-scroll-name-value|data-kind-of|aria-labelledby/).size).to eq(3)
  end

  it "joins the page's controller and action to its own, its own first" do
    element = scripted(data: { "controller" => "page other", action: "keyup->page#go" })

    expect([element["data-controller"], element["data-action"]])
      .to eq(["own page other", "click->own#go keyup->page#go"])
  end

  it "keeps its own controller and action when the page's are nil or blank" do
    element = scripted(data: { controller: nil, action: "" })

    expect([element["data-controller"], element["data-action"]]).to eq(["own", "click->own#go"])
  end

  it "keeps the page's value for a key of its own that has none" do
    expect(scripted(data: { unset: "page" })["data-unset"]).to eq("page")
  end

  it "drops false and nil entries of a class list" do
    expect(drawn(class: ["ms-1", false, nil, false && "d-none"])[:class]).to eq("own ms-1")
    expect(drawn(class: false)[:class]).to eq("own")
  end

  it "takes a class hash, with the names whose value holds" do
    expect(drawn(class: ["ms-1", { "d-none" => true, "mt-2" => false }])[:class]).to eq("own ms-1 d-none")
    expect(drawn(class: { "d-none" => false })[:class]).to eq("own")
  end

  it "refuses a look inside a class hash" do
    expect { MergingComponent.new(class: { "bg-danger" => true }) }
      .to raise_error(ArgumentError, /"bg-danger" is not a layout class/)
  end

  it "treats nil data, aria and class as not passed" do
    expect(drawn(data: nil, aria: nil, class: nil).native.attributes.keys)
      .to contain_exactly("class", "role", "data-kind", "aria-live")
  end

  it "escapes what a page passes" do
    hostile = %("><script>alert(1)</script>)
    element = drawn(title: hostile, data: { note: hostile })

    expect([element[:title], element["data-note"]]).to eq([hostile, hostile])
    expect(page).to have_no_css("script")
  end

  %w[m-0 ms-1 me-auto mt-n2 mx-md-3 mb-lg-0 d-none d-md-inline-block d-print-none d-lg-table-cell d-inline-grid
     align-self-center align-self-md-start order-2 order-md-last flex-fill flex-grow-1 flex-md-grow-0 flex-shrink-0
     flex-sm-row flex-column-reverse flex-wrap flex-sm-nowrap col col-md col-6 col-12 col-auto col-md-auto col-lg-10
     offset-1 offset-md-0 offset-xl-3 float-end float-md-start position-absolute position-sticky top-0 start-100
     translate-middle translate-middle-x w-100 w-auto h-100 h-auto text-truncate me-xxxl-3 d-xxxl-none
     col-xxxl-4].each do |name|
    it "takes the layout class #{name}" do
      expect(drawn(class: name)[:class]).to eq("own #{name}")
    end
  end

  %w[bg-danger text-bg-info text-white border border-0 rounded-pill shadow small fs-6 fw-bold p-2 px-3 py-md-1
     gap-1 text-center text-decoration-none opacity-50 badge js-row ms1 ms-9 w-10 mmt-1 col-form-label
     col-form-label-lg col-xs-4 col-13 col-0 offset-0 offset-12 offset d-nnoe d-md d-header order-chat order-9
     flex-grow flex-direction float-right align-self-middle position-middle w-20 w-md-50 h-10].each do |name|
    it "refuses #{name} as a class, saying what to do instead" do
      expect { MergingComponent.new(class: "ms-1 #{name}") }
        .to raise_error(ArgumentError, /"#{name}" is not a layout class.*add one.*data:/m)
    end
  end

  it "says which component refused a class and where its options are listed" do
    expect { MergingComponent.new(class: "bg-danger") }
      .to raise_error(ArgumentError, /layout class for MergingComponent\..*class comment of MergingComponent/m)
  end

  [:style, :onclick, :href, :dat, :titel, "id"].each do |name|
    it "refuses the argument #{name.inspect}" do
      expect { MergingComponent.new(**{ name => "x" }) }
        .to raise_error(ArgumentError, /MergingComponent takes no #{name}\./)
    end
  end
end
