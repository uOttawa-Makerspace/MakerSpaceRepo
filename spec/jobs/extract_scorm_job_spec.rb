# frozen_string_literal: true

require "rails_helper"

# The extraction itself is in spec/services/scorm_extractor_spec.rb; this is the job that runs it.
RSpec.describe ExtractScormJob, type: :job do
  let(:manifest) do
    <<~XML
      <?xml version="1.0"?>
      <manifest xmlns:adlcp="http://www.adlnet.org/xsd/adlcp_v1p3">
        <resources><resource identifier="r1" type="webcontent" href="start.html"/></resources>
      </manifest>
    XML
  end
  let(:package) do
    io = StringIO.new
    Zip::OutputStream.write_buffer(io) do |zip|
      { "imsmanifest.xml" => manifest, "start.html" => "<p>hi</p>", "assets/app.js" => "x=1" }.each do |name, body|
        zip.put_next_entry(name)
        zip.write(body)
      end
    end
    io.rewind
    io
  end
  let(:learning_module) do
    create(:learning_module).tap do |record|
      record.scorm_package.attach(io: package, filename: "pkg.zip", content_type: "application/zip")
      record.save!
    end
  end

  it "extracts the package of the module and marks it ready" do
    described_class.perform_now(learning_module.id)

    expect(learning_module.reload).to have_attributes(scorm_status: "ready", scorm_entry_point: "start.html")
    expect(learning_module.scorm_package_files.count).to eq(3)
  end

  it_behaves_like "a job that is safe to run twice" do
    before { learning_module }

    let(:run_job) { -> { described_class.perform_now(learning_module.id) } }
    let(:stored_state) { -> { SafeToRunTwice.table(LearningModule, ActiveStorage::Blob, ActiveStorage::Attachment) } }
  end
end
