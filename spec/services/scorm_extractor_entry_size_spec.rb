# frozen_string_literal: true

require "rails_helper"

# A package file that holds more data than the archive says is refused while it is read, so a small upload cannot
# expand without a bound (rubyzip checks every read from 3.9.0).
RSpec.describe ScormExtractor do
  let(:manifest) do
    %(<manifest><resources><resource href="index.html"><file href="index.html"/></resource></resources></manifest>)
  end
  let(:content) { "x" * 200_000 }

  # A valid package, and the same one with the size of index.html understated in both of its headers.
  def package(declared_size: nil)
    zip = Zip::OutputStream.write_buffer(StringIO.new(+"")) do |out|
      { "imsmanifest.xml" => manifest, "index.html" => content }.each do |name, body|
        out.put_next_entry(name)
        out.write(body)
      end
    end.string.b
    declared_size ? zip.gsub([content.bytesize].pack("V"), [declared_size].pack("V")) : zip
  end

  def extract(zip)
    learning_module = create(:learning_module)
    package = { io: StringIO.new(zip), filename: "package.zip", content_type: "application/zip" }
    learning_module.scorm_package.attach(package)
    learning_module.update_columns(scorm_status: LearningModule.scorm_statuses[:pending]) # rubocop:disable Rails/SkipsModelValidations
    described_class.new(learning_module).extract
    learning_module.reload
  end

  it "publishes a package whose files are as large as it says" do
    learning_module = extract(package)
    expect(learning_module.scorm_status).to eq("ready")
    expect(learning_module.scorm_package_files.map { |file| file.filename.to_s }).to include("index.html")
  end

  it "refuses a package with a file larger than it says, and keeps none of its files" do
    learning_module = extract(package(declared_size: 10))
    expect(learning_module.scorm_status).to eq("failed")
    expect(learning_module.scorm_error).to eq("the file is not a valid zip archive")
    expect(learning_module.scorm_package_files).to be_empty
    expect(ActiveStorage::Blob.where("key LIKE 'scorm/%'")).to be_empty
  end
end
