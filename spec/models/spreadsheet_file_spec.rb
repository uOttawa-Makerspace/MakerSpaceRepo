# frozen_string_literal: true

require "rails_helper"

RSpec.describe SpreadsheetFile do
  let(:package) do
    Axlsx::Package.new(created_at: Time.utc(2027, 1, 4, 9)).tap { |pkg| pkg.workbook.add_worksheet(name: "Report") { |sheet| sheet.add_row(["a"]) } }
  end
  let(:file) { described_class.new(package, "report.xlsx") }

  it "gives the workbook's bytes, a zip archive" do
    expect(file.bytes.byteslice(0, 2)).to eq("PK")
  end

  it "builds a mail attachment with the xlsx content type" do
    expect(file.attachment).to eq(mime_type: described_class::CONTENT_TYPE, content: file.bytes)
  end

  it "builds the options of a download with the xlsx content type and the file name" do
    expect(file.download_options).to eq(type: described_class::CONTENT_TYPE, filename: "report.xlsx")
  end
end
