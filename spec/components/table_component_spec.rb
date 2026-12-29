# frozen_string_literal: true

require "rails_helper"

RSpec.describe TableComponent, type: :component do
  let(:body) { ActiveSupport::SafeBuffer.new("<tbody><tr><td>A cell</td></tr></tbody>") }

  def render_table(**arguments)
    render_inline(described_class.new(name: "Members", **arguments)) { body }
  end

  it "draws a striped table with the block inside a box the table-scroll controller looks after" do
    render_table

    expect(page).to have_css("div.table-scroll[data-controller='table-scroll'] > table.table.table-striped td",
                             text: "A cell")
    expect(page).to have_css("table[class='table table-striped']")
  end

  it "gives the controller the name and puts no region or tab stop in the page itself" do
    render_table

    expect(page).to have_css("div[data-table-scroll-name-value='Members']")
    expect(page).to have_no_css("[role], [tabindex], [aria-label]")
  end

  it "requires a name" do
    expect { described_class.new }.to raise_error(ArgumentError, /name/)
    expect { described_class.new(name: " ") }.to raise_error(ArgumentError, "a table needs a name")
  end

  it "sets the table's id" do
    render_table(id: "admin-index")

    expect(page).to have_css("div.table-scroll > table#admin-index")
  end

  it "adds the class findSession looks the table up by" do
    render_table(search_class: "sessions-table")

    expect(page).to have_css("table.sessions-table.table")
  end

  it "sortable: true puts the table-sort controller on the table, beside the box's own" do
    render_table(sortable: true)

    expect(page).to have_css("div.table-scroll[data-controller='table-scroll'] > table[data-controller='table-sort']")
  end

  it "puts no controller on a table that is not sortable" do
    render_table(sortable: false)

    expect(page.find("table").native.attributes.keys).to eq(["class"])
  end

  it "raises on a sortable that is not true or false" do
    expect { described_class.new(name: "x", sortable: "yes") }
      .to raise_error(KeyError, /TableComponent has no sortable "yes"\. It knows false, true\./)
  end

  it "takes only one class name as the search class" do
    ["a b", "a\"><script>", "Upper", ""].each do |value|
      expect { described_class.new(name: "x", search_class: value) }.to raise_error(ArgumentError, /one class name/)
    end
  end

  { align: { start: nil, center: "text-center" },
    kind: { plain: nil, admin_list: "admin-table" } }.each do |option, values|
    values.each do |value, added|
      it "#{option}: #{value.inspect} adds #{added || 'nothing'}" do
        render_table(option => value)

        expect(page.find("table")[:class].split).to match_array(["table", "table-striped", added].compact)
      end
    end

    it "raises on an unknown #{option}" do
      expect { described_class.new(name: "x", option => :sideways) }
        .to raise_error(KeyError, /TableComponent has no #{option} :sideways\. It knows/)
    end
  end

  it "writes these attributes and no others when the page passes none" do
    render_table

    box = page.find("div.table-scroll")
    expect(box.native.attributes.transform_values(&:value)).to eq(
      "class" => "table-scroll", "data-controller" => "table-scroll", "data-table-scroll-name-value" => "Members"
    )
    expect(box.find("table").native.attributes.keys).to eq(["class"])
  end

  describe "what a page passes" do
    it "puts layout classes on the box around the table, after its own" do
      render_table(class: ["mt-3", { "d-none" => true }])

      expect(page.find("div.table-scroll")[:class]).to eq("table-scroll mt-3 d-none")
      expect(page.find("table")[:class]).to eq("table table-striped")
    end

    it "puts attributes on the box, and keeps id on the table" do
      render_table(id: "members", title: "All", data: { list_target: "list" }, aria: { describedby: "note" })

      expect(page).to have_css(
        "div.table-scroll[title='All'][data-list-target='list'][aria-describedby='note']:not([id]) > table#members"
      )
      expect(page.find("table").native.attributes.keys).to contain_exactly("class", "id")
    end

    it "joins the page's controller to table-scroll and keeps the table's name over the page's" do
      render_table(data: { controller: "rows", "table-scroll-name-value" => "Other" })

      box = page.find("div.table-scroll")
      expect([box["data-controller"], box["data-table-scroll-name-value"]]).to eq(["table-scroll rows", "Members"])
    end

    it "does not take a look as a class" do
      expect { described_class.new(name: "x", class: "table-sm") }
        .to raise_error(ArgumentError, /"table-sm" is not a layout class for TableComponent/)
    end

    it "does not take a misspelt or made-up option" do
      %i[space_above space_below sortname].each do |option|
        expect { described_class.new(name: "x", option => "mt-3") }
          .to raise_error(ArgumentError, /TableComponent takes no #{option}\./)
      end
    end

    [
      { role: "region" },
      { tabindex: 0 },
      { aria: { label: "x" } },
      { aria: { "label" => "x" } },
      { aria: { labelledby: "x" } }
    ].each do |passed|
      it "refuses #{passed.inspect}, which the table-scroll controller writes and removes itself" do
        expect { described_class.new(name: "x", **passed) }
          .to raise_error(ArgumentError, /TableComponent names its box and makes it reachable itself/)
      end
    end
  end

  it "escapes the name, and a plain string the block returns" do
    render_inline(described_class.new(name: "\"><b>x</b>")) { "<i>not markup</i>" }

    expect(page).to have_no_css("b, i", visible: :all)
    expect(page).to have_css("div[data-table-scroll-name-value='\"><b>x</b>']")
    expect(page).to have_text("<i>not markup</i>")
  end
end
