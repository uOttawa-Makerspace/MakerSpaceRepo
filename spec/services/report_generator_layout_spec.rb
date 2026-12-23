# frozen_string_literal: true

require "rails_helper"
require "zip"

# The layout of the report workbooks beyond their cell values (those are in
# report_generator_workbooks_spec.rb): which cells are merged, which rows are
# shaded grey, which cells are centred or bordered, the cell types and the
# column widths, read from the workbook file itself.
RSpec.describe ReportGenerator do
  let(:march_10) { Time.utc(2026, 3, 10, 15, 0, 0) }
  let(:from) { Time.zone.local(2026, 3, 1) }
  let(:to) { Time.zone.local(2026, 3, 31) }

  # { sheet name => { merges:, rows: { row number => [[ref, style index, type]] }, cols: } } and the styles part.
  def layout(package)
    parts = xml_parts(package)
    names = parts["xl/workbook.xml"].css("sheet").map { |s| s["name"] }
    @styles = parts["xl/styles.xml"]
    names.each_with_index.to_h { |name, i| [name, sheet_layout(parts["xl/worksheets/sheet#{i + 1}.xml"])] }
  end

  # { path in the workbook file => parsed XML without namespaces }
  def xml_parts(package)
    parts = {}
    Zip::InputStream.open(StringIO.new(package.to_stream.read)) do |zip|
      while (entry = zip.get_next_entry)
        parts[entry.name] = Nokogiri::XML(zip.read).remove_namespaces!
      end
    end
    parts
  end

  def sheet_layout(doc)
    {
      merges: doc.css("mergeCell").map { |m| m["ref"] },
      rows: doc.css("sheetData row").to_h { |r| [r["r"].to_i, r.css("c").map { |c| [c["r"], c["s"].to_i, c["t"]] }] },
      cols: doc.css("cols col").map { |c| [c["min"].to_i, c["width"].to_f.round(2)] }
    }
  end

  # What a style index looks like: fill colour, bold, horizontal and vertical
  # alignment, the border edges drawn and the number format.
  def look(index)
    xf = @styles.css("cellXfs xf")[index]
    fill = @styles.css("fills fill")[xf["fillId"].to_i].at_css("fgColor")&.[]("rgb")
    font = @styles.css("fonts font")[xf["fontId"].to_i]
    border = @styles.css("borders border")[xf["borderId"].to_i]
    align = xf.at_css("alignment")
    {
      fill: fill, bold: !font.at_css("b").nil?, horizontal: align&.[]("horizontal"), vertical: align&.[]("vertical"),
      edges: %w[left right top bottom].select { |e| border.at_css("#{e}[style]") }, format: xf["numFmtId"].to_i
    }
  end

  # The grey rows of a sheet, by row number.
  def grey_rows(sheet)
    sheet[:rows].select { |_, cells| cells.any? && look(cells.first[1])[:fill]&.end_with?("DDDDDD") }.keys
  end

  def lab_visits(space, user, count = 1)
    count.times { create(:lab_session, space: space, user: user, created_at: march_10) }
  end

  # Six people in three identities and three departments, two faculties per
  # identity and two levels per department, so every group spans two rows
  # whatever order the rows come back in.
  def six_people
    [
      %w[undergrad Engineering BASc\ in\ Mechanical\ Engineering], %w[undergrad Arts Master\ of\ Mechanical\ Arts],
      %w[grad Engineering BASc\ in\ Civil\ Engineering], %w[grad Science PhD\ Civil],
      %w[community_member Arts Honours\ BA\ History], ["community_member", "Science", ""]
    ].map do |identity, faculty, program|
      create(:user, :student, created_at: march_10, identity: identity, faculty: faculty, program: program)
    end
  end

  describe ".generate_visitors_report", mutant_expression: ReportMutantExpressions::VISITORS do
    let!(:alpha) { create(:space, name: "Alpha") }
    let!(:beta) { create(:space, name: "Beta") }

    before do
      people = six_people
      people.each_with_index { |person, i| lab_visits(alpha, person, 1 + (i % 2)) }
      lab_visits(beta, people.first, 3)
    end

    let(:book) { layout(described_class.generate_visitors_report(from, to)) }

    it "merges each identity's faculty rows and each department's level rows, from the row above the group" do
      expect(book.transform_values { |sheet| sheet[:merges] }).to eq(
        "Report" => %w[A23:A24 A25:A26 A27:A28 A31:A32 A33:A34 A35:A36],
        "Alpha" => %w[A21:A22 A23:A24 A25:A26 A29:A30 A31:A32 A33:A34],
        "Beta" => %w[A17:A17 A20:A20],
        "Programs" => []
      )
    end

    it "shades every other group grey, the alternation carrying on from the faculty table into the department table" do
      expect(book.transform_values { |sheet| grey_rows(sheet) }).to eq(
        "Report" => [23, 24, 27, 28, 33, 34], "Alpha" => [21, 22, 25, 26, 31, 32], "Beta" => [17],
        "Programs" => []
      )
    end

    it "centres the grouped rows vertically, borders the date header and underlines each table header" do
      report = book["Report"]
      grouped = (23..28).to_a + (31..36).to_a
      expect(grouped.map { |n| look(report[:rows][n].first[1])[:vertical] }.uniq).to eq(["center"])
      expect(report[:rows].keys - grouped).to all(satisfy { |n| report[:rows][n].none? { |c| look(c[1])[:vertical] } })
      expect([1, 2, 3].map { |n| report[:rows][n].map { |c| look(c[1])[:edges] } }).to eq(
        [[%w[left top], %w[right top]], [%w[left], %w[right]], [%w[left bottom], %w[right bottom]]]
      )
      expect(report[:rows].select { |_, cells| cells.any? && look(cells.first[1])[:edges] == %w[bottom] }.keys)
        .to eq([9, 14, 17, 22, 30])
    end

    it "writes labels as text and counts as numbers" do
      row = book["Report"][:rows][24]
      expect(row.map { |c| c[2] }).to eq(%w[inlineStr n inlineStr n inlineStr inlineStr])
    end

    it "sizes each column to its contents" do
      expect(book.transform_values { |sheet| sheet[:cols] }).to eq(
        "Report" => [[1, 30.8], [2, 28.05], [3, 4.95], [4, 24.75], [5, 4.95], [6, 16.5]],
        "Alpha" => [[1, 31.35], [2, 28.05], [3, 4.95], [4, 24.75], [5, 4.95], [6, 16.5]],
        "Beta" => [[1, 29.7], [2, 28.05], [3, 4.95], [4, 24.75], [5, 4.95], [6, 16.5]],
        "Programs" => [[1, 36.3], [2, 28.05], [3, 4.95], [4, 24.75]]
      )
    end
  end

  describe "titles and table headings" do
    before { six_people }

    # The run properties of a cell's text: which of bold and underline it has.
    def emphasis(sheet, ref)
      sheet.css("c[r=#{ref}] rPr > *").to_h { |property| [property.name, property["val"]] }.slice("b", "u")
    end

    it "writes a title bold and underlined, and each heading cell bold over a thick black line" do
      package = described_class.generate_new_users_report(from, to)
      faculties = xml_parts(package).fetch("xl/worksheets/sheet2.xml")
      expect(emphasis(faculties, "A5")).to eq("b" => "1", "u" => "single")
      expect(%w[A6 B6].map { |ref| emphasis(faculties, ref) }).to eq([{ "b" => "1" }] * 2)
      headings = layout(package)["Faculties"][:rows][6]
      expect(headings.map { |cell| look(cell[1])[:edges] }).to eq([%w[bottom]] * 2)
      line = @styles.css("borders border bottom[style]").map { |edge| [edge["style"], edge.at_css("color")["rgb"]] }
      expect(line).to include(%w[thick 00000000])
    end
  end

  describe ".generate_certifications_report", mutant_expression: ReportMutantExpressions::CERTIFICATIONS do
    let!(:alpha) { create(:space, name: "Alpha") }
    let!(:beta) { create(:space, name: "Beta") }
    let(:laser) { create(:training, name: "Laser") }
    let(:saw) { create(:training, name: "Saw") }

    def certify(session, count)
      count.times { create(:certification, training_session: session, training: session.training, created_at: session.created_at) }
    end

    before do
      certify(create(:training_session, space: alpha, training: laser, course: "GNG2101", created_at: march_10), 2)
      certify(create(:training_session, space: alpha, training: saw, course: nil, created_at: march_10), 1)
      certify(create(:training_session, space: beta, training: saw, course: "", created_at: march_10), 3)
      no_space = create(:training_session, space: alpha, training: laser, course: "GNG1103", created_at: march_10)
      no_space.update_columns(space_id: nil)
      certify(no_space, 1)
    end

    let(:book) { layout(described_class.generate_certifications_report(from, to)) }

    it "merges each course heading and the Total heading over their two columns" do
      expect(book.keys).to eq(%w[Beta Alpha Unknown total])
      expect(book.values.map { |sheet| sheet[:merges] }.uniq).to eq([%w[B6:C6 D6:E6 F6:G6 H6:I6 J6:K6]])
    end

    it "centres the headings and the table, borders the date header, and writes counts as numbers" do
      sheet = book["Alpha"]
      expect((6..10).flat_map { |n| sheet[:rows][n].map { |c| look(c[1])[:horizontal] } }.uniq).to eq(["center"])
      expect((1..5).flat_map { |n| sheet[:rows].fetch(n, []).map { |c| look(c[1])[:horizontal] } }.uniq).to eq([nil])
      expect((2..4).map { |n| sheet[:rows][n].map { |c| look(c[1])[:edges] } }).to eq(
        [[%w[left top], %w[right top]], [%w[left], %w[right]], [%w[left bottom], %w[right bottom]]]
      )
      expect((6..7).flat_map { |n| sheet[:rows][n].map { |c| c[2] } }.uniq).to eq(["inlineStr"])
      expect((8..10).map { |n| sheet[:rows][n].map { |c| c[2] } }.uniq).to eq([["inlineStr"] + ["n"] * 10])
    end

    it "sizes the first column to the sheet title and the others to their contents" do
      expect(book.transform_values { |sheet| sheet[:cols].first }).to eq(
        "Beta" => [1, 32.0], "Alpha" => [1, 33.0], "Unknown" => [1, 35.0], "total" => [1, 33.0]
      )
      expect(book.values.map { |sheet| sheet[:cols].drop(1) }.uniq).to eq(
        [[[2, 23.1], [3, 17.6], [4, 23.1], [5, 17.6], [6, 23.1], [7, 17.6], [8, 23.1], [9, 17.6], [10, 23.1],
          [11, 17.6]]]
      )
    end
  end

  describe ".generate_new_users_report", mutant_expression: ReportMutantExpressions::NEW_USERS do
    before { six_people }

    let(:book) { layout(described_class.generate_new_users_report(from, to)) }

    it "Faculties: merges each department's level rows from the row above, shading every other department grey" do
      faculties = book["Faculties"]
      expect(faculties[:merges]).to eq(%w[A14:A15 A16:A17 A18:A19])
      expect(grey_rows(faculties)).to eq([14, 15, 18, 19])
      expect((14..19).map { |n| look(faculties[:rows][n].first[1])[:vertical] }.uniq).to eq(["center"])
      expect(faculties[:cols]).to eq([[1, 55.0], [2, 19.8], [3, 4.95], [4, 13.2]])
    end

    it "has no merges or shading on the other sheets, and sizes Demographics to its contents" do
      expect(book.values_at("Demographics", "Report").map { |sheet| [sheet[:merges], grey_rows(sheet)] })
        .to eq([[[], []], [[], []]])
      expect(book["Demographics"][:cols]).to eq([[1, 36.3], [2, 14.3]])
    end
  end

  describe "the new users gender chart", mutant_expression: ReportMutantExpressions::NEW_USERS do
    before do
      { "Male" => 3, "Female" => 2, "Other" => 1, "Prefer not to specify" => 4, nil => 6 }.each do |gender, count|
        create_list(:user, count, created_at: march_10).each { |user| user.update_columns(gender: gender) }
      end
      create(:user, created_at: Time.utc(2026, 2, 1), gender: "Male")
    end

    let(:parts) { xml_parts(described_class.generate_new_users_report(from, to)) }
    let(:chart) { parts.fetch("xl/charts/chart1.xml") }

    it "is a titled, tilted pie with a legend and a percentage on each slice" do
      expect(chart.css("plotArea pie3DChart").size).to eq(1)
      expect(chart.at_css("chart > title").text).to eq("Gender of new users")
      expect(chart.at_css("view3D rotX")["val"]).to eq("90")
      expect(chart.at_css("chart > legend")).to be_present
      expect(chart.at_css("dLbls showPercent")["val"]).to eq("true")
      expect(chart.at_css("dLbls dLblPos")["val"]).to eq("bestFit")
    end

    it "draws the males, the females and the other answers in their colours, leaving out users with no gender" do
      series = chart.at_css("ser")
      expect(series.css("cat v").map(&:text)).to eq(["Male", "Female", "Other/Prefer not to specify"])
      expect(series.css("val v").map(&:text)).to eq(%w[3 2 5])
      expect(series.css("dPt srgbClr").map { |colour| colour["val"] }.first(3)).to eq(%w[1FC3AA 8624F5 A8A8A8])
    end

    it "sits beside the dates of the Report sheet, over columns D to F and the first twelve rows" do
      expect(parts.fetch("xl/worksheets/_rels/sheet3.xml.rels").to_s).to include("drawing1.xml")
      drawing = parts.fetch("xl/drawings/drawing1.xml")
      corners = %w[from to].map { |corner| drawing.css("#{corner} col, #{corner} row").map(&:text) }
      expect(corners).to eq([%w[3 0], %w[6 12]])
    end
  end

  describe ".generate_training_attendees_report", mutant_expression: ReportMutantExpressions::ATTENDEES do
    let!(:alpha) { create(:space, name: "Alpha") }

    before do
      session = create(:training_session, space: alpha, created_at: march_10)
      2.times { create(:certification, training_session: session, training: session.training, created_at: march_10) }
    end

    it "shows the monthly and weekly averages with one decimal place and underlines the headers" do
      sheet = layout(described_class.generate_training_attendees_report(from, to))["Report - Alpha"]
      one_decimal = sheet[:rows].flat_map { |_, cells| cells.select { |c| look(c[1])[:format] == 102 }.map(&:first) }
      expect(one_decimal).to eq(%w[A10 B10 A13 B13 C13 D13 E13 F13 G13])
      underlined = sheet[:rows].select { |_, cells| cells.any? && look(cells.first[1])[:edges] == %w[bottom] }.keys
      expect(underlined).to eq([5, 9, 12])
      expect(sheet[:rows][6].map { |c| c[2] }).to eq(["inlineStr"] * 5 + [nil, "inlineStr", nil, nil])
    end
  end
end
