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

  it "adds the class sortTable looks the table up by" do
    render_table(sort_name: "sessions-table")

    expect(page).to have_css("table.sessions-table.table")
  end

  it "takes only one class name as the sort name" do
    ["a b", "a\"><script>", "Upper", ""].each do |value|
      expect { described_class.new(name: "x", sort_name: value) }.to raise_error(ArgumentError, /one class name/)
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
      expect { described_class.new(name: "x", option => :sideways) }.to raise_error(KeyError)
    end
  end

  it "takes no option that places or styles the table" do
    %i[class space_above space_below].each do |option|
      expect { described_class.new(name: "x", option => "mt-3") }.to raise_error(ArgumentError, /unknown keyword/)
    end
  end

  it "escapes the name, and a plain string the block returns" do
    render_inline(described_class.new(name: "\"><b>x</b>")) { "<i>not markup</i>" }

    expect(page).to have_no_css("b, i", visible: :all)
    expect(page).to have_css("div[data-table-scroll-name-value='\"><b>x</b>']")
    expect(page).to have_text("<i>not markup</i>")
  end
end
