require 'zip'

# Helper module to create a zip file for learning module scorm testing. Zip with
# two files, one is the manifest and the other is an index
module ScormZipHelper
  extend self
  extend ActionDispatch::TestProcess

  def create_scorm_zip(entry_point = 'index.html', nested_dir: nil)
    path = Rails.root.join('tmp', "test_scorm_#{ENV['TEST_ENV_NUMBER']}_#{Process.pid}.zip")

    Zip::OutputStream.open(path) do |zip|
      zip.put_next_entry([nested_dir, 'imsmanifest.xml'].compact.join('/'))
      zip.write(<<~XML)
        <?xml version="1.0" encoding="UTF-8"?>
        <manifest>
          <resources>
            <resource identifier="res1" type="webcontent" adlcp:scormtype="sco" href="#{entry_point}"/>
          </resources>
        </manifest>
      XML

      zip.put_next_entry([nested_dir, entry_point].compact.join('/'))
      zip.write('<html><body>SCORM Content</body></html>')
    end

    Rack::Test::UploadedFile.new(path, 'application/zip')
  end

  # What the module form posts after a direct upload: the signed id of a zip that is stored already.
  def create_uploaded_scorm_zip(entry_point = 'index.html')
    zip = create_scorm_zip(entry_point) # held here: its Tempfile goes when the object is collected
    File.open(zip.path, 'rb') do |io|
      ActiveStorage::Blob.create_and_upload!(io:, filename: 'package.zip', content_type: 'application/zip').signed_id
    end
  end
end
