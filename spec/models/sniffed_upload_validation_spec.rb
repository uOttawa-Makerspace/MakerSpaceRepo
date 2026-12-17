# frozen_string_literal: true

require "rails_helper"

RSpec.describe SniffedUploadValidation do
  include ContentSpecHelpers

  def stored_blob(filename, content)
    ActiveStorage::Blob.create_and_upload!(io: StringIO.new(content), filename: filename, identify: false)
  end

  let(:proposal) { create(:project_proposal) }
  let(:evil) { stored_blob("evil.exe", "MZ" + ("\x00" * 200)) }
  let(:fine) { stored_blob("ok.txt", "hello") }

  # a rejected direct-upload blob comes back as a persisted Blob on the next attach
  it "never stores a rejected direct-upload blob when a second attach follows" do
    expect(proposal.project_files.attach(evil.signed_id)).to be_falsey
    proposal.project_files.attach(fine.signed_id)
    expect(proposal.reload.project_files.map { |f| f.filename.to_s }).to be_empty
  end

  it "re-submitting the blob a has_one record already holds (edit form signed_id) saves without error" do
    repo_file = create(:repo_file, repository: create(:repository, owner: create(:user)))
    expect { repo_file.update!(file: repo_file.file.signed_id) }.not_to raise_error
    expect(repo_file.reload.file).to be_attached
  end

  it "re-submitting the avatar blob via signed_id saves" do
    user = create(:user)
    user.avatar.attach(content_named_upload("a.png", content: "\x89PNG\r\n\x1a\n".b + ("\x00" * 40), type: "image/png"))
    expect { user.update!(avatar: user.avatar.signed_id) }.not_to raise_error
  end

  it "a revision copy keeps files whose blob is already attached to the old proposal, even legacy ones" do
    old = create(:project_proposal)
    ActiveStorage::Attachment.create!(record: old, name: "project_files", blob: evil) # predates the validation
    copy = create(:project_proposal)
    old.project_files.each { |f| copy.project_files.attach(f.blob) }
    expect(copy.reload.project_files.map { |f| f.filename.to_s }).to eq(["evil.exe"])
  end

  it "validates a blob attached under another policy: a proposal file offered as an avatar is refused" do
    other = create(:project_proposal)
    other.project_files.attach(content_named_upload("tiny.txt", content: "just text"))
    blob = other.project_files.first.blob
    user = create(:user)
    expect(user.update(avatar: blob.signed_id)).to be(false)
    expect(user.errors[:avatar].join).to include("not allowed")
    expect(user.reload.avatar).not_to be_attached
  end

  it "validates a proposal-file blob offered as a video" do
    other = create(:project_proposal)
    other.project_files.attach(content_named_upload("tiny.txt", content: "just text"))
    video = Video.new(video: [other.project_files.first.blob.signed_id])
    expect(video).not_to be_valid
  end

  it "sniffed_upload_problems reports an unknown attachable type as a problem instead of raising" do
    expect(proposal.sniffed_upload_problems(:project_files, Object.new).join).to include("not allowed")
    expect(proposal.sniffed_upload_problems(:project_files, "a signed id")).not_to be_empty
    expect(proposal.sniffed_upload_problems(:project_files, nil)).not_to be_empty
  end

  it "sniffed_upload_problems ignores the file name for a rule without name fallback" do
    text_named_png = content_named_upload("photo.png", content: "just some text", type: "image/png")
    I18n.with_locale(:en) do
      expect(create(:user).sniffed_upload_problems(:avatar, text_named_png))
        .to eq(["photo.png has a file type that is not allowed (application/octet-stream)"])
    end
  end

  it "sniffed_upload_problems accepts a fixed size limit as well as a callable one" do
    rule = { allow: nil, deny: nil, max_size: 4, name_fallback: true, if: nil, unless: nil }
    allow(proposal).to receive(:sniffed_upload_rules).and_return(project_files: [rule])
    I18n.with_locale(:en) do
      expect(proposal.sniffed_upload_problems(:project_files, content_named_upload("five.txt", content: "hello")))
        .to eq(["five.txt is too large (maximum is 4 Bytes)"])
    end
  end

  it "words the problems of an incoming upload in the request language" do
    exe = content_named_upload("evil.exe", content: "MZ" + ("\x00" * 200))
    big = content_named_upload("big.txt", content: "hello")
    allow(big).to receive(:size).and_return(10.gigabytes)
    english = I18n.with_locale(:en) { proposal.sniffed_upload_problems(:project_files, exe) }
    french = I18n.with_locale(:fr) { proposal.sniffed_upload_problems(:project_files, exe) }
    expect(english).to eq(["evil.exe has a file type that is not allowed (application/x-dosexec)"])
    expect(french).to eq(["evil.exe a un type de fichier non autorisé (application/x-dosexec)"])
    expect(I18n.with_locale(:fr) { proposal.sniffed_upload_problems(:project_files, big) }.first)
      .to match(/\Abig\.txt est trop volumineux \(maximum : /)
    expect(I18n.with_locale(:en) { proposal.sniffed_upload_problems(:project_files, big) }.first)
      .to match(/\Abig\.txt is too large \(maximum is /)
  end

  it "turns a storage-service error while sniffing into a validation error, not an exception" do
    allow_any_instance_of(ActiveStorage::Service::DiskService).to receive(:download_chunk).and_raise(ActiveStorage::IntegrityError, "InvalidRange")
    expect(Rails.error).to receive(:report).with(instance_of(ActiveStorage::IntegrityError), hash_including(handled: true))
    expect { proposal.project_files.attach(fine.signed_id) }.not_to raise_error
    expect(proposal.errors[:project_files].join).to include("unreadable")
    expect(proposal.reload.project_files).not_to be_attached
  end

  it "does not hide a programming error (NoMethodError) raised while reading the stored object" do
    allow_any_instance_of(ActiveStorage::Service::DiskService).to receive(:download_chunk).and_raise(NoMethodError, "bug")
    expect { proposal.project_files.attach(fine.signed_id) }.to raise_error(NoMethodError)
  end

  it "treats a missing stored object as unreadable without reporting" do
    allow_any_instance_of(ActiveStorage::Service::DiskService).to receive(:download_chunk).and_raise(ActiveStorage::FileNotFoundError)
    expect(Rails.error).not_to receive(:report)
    proposal.project_files.attach(fine.signed_id)
    expect(proposal.errors[:project_files].join).to include("unreadable")
  end

  it "treats an S3 zero-byte object (InvalidRange) as unreadable without reporting, resolving the AWS class lazily" do
    invalid_range = Class.new(StandardError)
    stub_const("Aws::S3::Errors::InvalidRange", invalid_range)
    allow_any_instance_of(ActiveStorage::Service::DiskService).to receive(:download_chunk).and_raise(invalid_range)
    expect(Rails.error).not_to receive(:report)
    proposal.project_files.attach(fine.signed_id)
    expect(proposal.errors[:project_files].join).to include("unreadable")
  end

  it "reports an AWS service error that is not an empty object, resolving the class lazily" do
    stub_const("Aws::Errors::ServiceError", Class.new(StandardError))
    boom = Class.new(Aws::Errors::ServiceError)
    stub_const("Aws::S3::Errors::SlowDown", boom)
    allow_any_instance_of(ActiveStorage::Service::DiskService).to receive(:download_chunk).and_raise(boom)
    expect(Rails.error).to receive(:report).with(instance_of(boom), hash_including(handled: true))
    proposal.project_files.attach(fine.signed_id)
    expect(proposal.errors[:project_files].join).to include("unreadable")
  end

  it "treats a closed stream as unreadable (a tempfile closed after it was attached)" do
    tf = Tempfile.new("a9")
    tf.write("hello")
    tf.flush
    pp = build(:project_proposal)
    pp.project_files.attach(io: tf, filename: "a.txt", content_type: "text/plain")
    tf.close
    expect(pp.valid?).to be(false)
    expect(pp.errors[:project_files].join).to include("unreadable")
  ensure
    tf&.close!
  end

  it "opens a Pathname attachable in block form so the descriptor is closed" do
    dir = Dir.mktmpdir("a9")
    path = Pathname.new(dir).join("note.txt")
    path.write("hello")
    block_forms = []
    allow(path).to receive(:open).and_wrap_original do |orig, *args, &blk|
      block_forms << !blk.nil?
      blk ? orig.call(*args, &blk) : orig.call(*args)
    end
    pp = build(:project_proposal)
    pp.project_files.attach(path)
    pp.valid?
    expect(block_forms).to include(true) # the sniff; ActiveStorage's own open is the non-block one
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "stores the allowed blob on its own" do
    proposal.project_files.attach(fine.signed_id)
    expect(proposal.reload.project_files.map { |f| f.filename.to_s }).to eq(["ok.txt"])
  end

  it "does not re-inspect a blob that is already attached to the record" do
    proposal.project_files.attach(fine.signed_id)
    proposal.project_files.attach(content_named_upload("b.txt", content: "two"))
    expect(proposal.reload.project_files.count).to eq(2)
  end

  it "rejects a persisted blob that is not attached here even when it is a plain Blob attachable" do
    expect(proposal.project_files.attach(evil)).to be_falsey
    expect(proposal.reload.project_files).not_to be_attached
  end
end

# Denylist for general project files: formats Marcel sniffs to types an allow-list would have missed
RSpec.describe SniffedUploadValidation, "general project-file denylist" do
  include ContentSpecHelpers

  let(:proposal) { build(:project_proposal) }

  def valid_with?(name, content, type = "application/octet-stream")
    pp = build(:project_proposal)
    pp.project_files.attach(content_named_upload(name, content: content, type: type))
    pp.valid?
  end

  {
    "design.ai" => "%PDF-1.5\n%\xC2\xB5\xC2\xB6\nAdobe Illustrator",
    "map.xml" => "<?xml version='1.0'?><gpx></gpx>",
    "art.eps" => "%!PS-Adobe-3.0 EPSF-3.0\n",
    "song.mp3" => "ID3\x03\x00\x00\x00\x00\x00\x00".b + ("\x00" * 40),
    "part.sldprt" => "\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1".b + ("\x00" * 100),
    "plan.dwg" => "AC1032".b + ("\x00" * 40),
    "a.stl" => "solid x\nfacet normal 0 0 0\n",
    "b.gcode" => "G28\n"
  }.each do |name, body|
    it "accepts #{name}" do
      expect(valid_with?(name, body)).to be(true)
    end
  end

  {
    "run.exe" => ["MZ" + ("\x00" * 100), "application/octet-stream"],
    "elf.bin" => ["\x7FELF".b + ("\x00" * 60), "application/octet-stream"],
    "s.sh" => ["#!/bin/sh\necho hi\n", "text/plain"],
    "page.txt" => ["<!DOCTYPE html><html><script>alert(1)</script></html>", "text/plain"],
    "x.js" => ["function f(){}\n", "text/plain"],
    "mac.bin" => ["\xCF\xFA\xED\xFE".b + ("\x00" * 60), "application/octet-stream"],
    "setup.msi" => ["x", "application/octet-stream"],
    "a.vbs" => ["WScript.Echo 1", "text/plain"],
    "a.jar" => ["PK\x03\x04".b + ("\x00" * 40), "application/octet-stream"],
    "a.swf" => ["CWS\x09".b + ("\x00" * 40), "application/octet-stream"],
    "a.class" => ["\xCA\xFE\xBA\xBE".b + ("\x00" * 60), "application/octet-stream"]
  }.each do |name, (body, type)|
    it "refuses #{name}" do
      expect(valid_with?(name, body, type)).to be(false)
    end
  end
end

RSpec.describe RepoFile, "sniff rules for the same attachment name" do
  include ContentSpecHelpers

  it "keeps every declared rule, not only the last" do
    expect(RepoFile.sniffed_upload_rules.fetch(:file).size).to eq(2)
  end

  it "refuses a general-repository blob re-attached to a proficient-project RepoFile" do
    general = RepoFile.create!(repository: create(:repository, owner: create(:user)),
                               file: content_named_upload("a.zip", content: "PK\x03\x04".b + ("\x00" * 40), type: "application/zip"))
    reuse = RepoFile.new(proficient_project: create(:proficient_project), file: general.file.signed_id)
    expect(reuse).not_to be_valid
    expect(reuse.errors[:file].join).to include("not allowed")
  end

  it "still lets a RepoFile re-submit its own blob (repository edit form)" do
    general = RepoFile.create!(repository: create(:repository, owner: create(:user)),
                               file: content_named_upload("a.zip", content: "PK\x03\x04".b + ("\x00" * 40), type: "application/zip"))
    expect(general.update(file: general.file.signed_id)).to be(true)
  end

  it "pre-checks an upload against the rule that applies to the record" do
    zip = content_named_upload("a.zip", content: "PK\x03\x04".b + ("\x00" * 40), type: "application/zip")
    expect(RepoFile.new(repository: create(:repository, owner: create(:user))).sniffed_upload_problems(:file, zip)).to be_empty
    expect(RepoFile.new(proficient_project: create(:proficient_project)).sniffed_upload_problems(:file, zip)).not_to be_empty
  end
end

RSpec.describe SniffedUploadValidation, "leading bytes of each kind of attachable" do
  include ContentSpecHelpers

  let(:proposal) { create(:project_proposal) }

  def leading_bytes(attachable, blob = nil)
    proposal.send(:upload_leading_bytes, attachable, blob)
  end

  def in_tmpdir
    Dir.mktmpdir { |dir| yield Pathname.new(dir) }
  end

  it "reads an uploaded file and stops at the sniff limit" do
    upload = content_named_upload("big.txt", content: "a" * (SniffedUploadValidation::SNIFF_BYTES + 10))
    expect(leading_bytes(upload).bytesize).to eq(SniffedUploadValidation::SNIFF_BYTES)
    expect(leading_bytes(content_named_upload("a.txt", content: "hello"))).to eq("hello")
  end

  it "reads the io of a hash attachable" do
    expect(leading_bytes({ io: StringIO.new("hello") })).to eq("hello")
  end

  it "reads an open File" do
    in_tmpdir do |dir|
      path = dir.join("note.txt")
      path.write("file body")
      File.open(path) { |file| expect(leading_bytes(file)).to eq("file body") }
    end
  end

  it "reads a Pathname and closes it again" do
    in_tmpdir do |dir|
      path = dir.join("note.txt")
      path.write("path body")
      expect(leading_bytes(path)).to eq("path body")
    end
  end

  it "treats a missing path as unreadable" do
    in_tmpdir { |dir| expect(leading_bytes(dir.join("missing.txt"))).to be_nil }
  end

  it "treats a closed stream as unreadable" do
    io = StringIO.new("gone")
    io.close
    expect(leading_bytes({ io: io })).to be_nil
  end

  it "reads the stored object of a persisted blob given as the attachable" do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("stored"), filename: "s.txt", identify: false)
    expect(leading_bytes(blob, blob)).to eq("stored")
  end

  it "has nothing to read for an unsaved blob, no blob or an unknown attachable" do
    expect(leading_bytes(ActiveStorage::Blob.new, ActiveStorage::Blob.new)).to be_nil
    expect(leading_bytes(Object.new, nil)).to be_nil
    expect(leading_bytes("a signed id", nil)).to be_nil
  end
end

# The private checks, called on a real host model (a project proposal) with the blob sizes and rules set directly
RSpec.describe SniffedUploadValidation, "size and type checks",
               mutant_expression: ["SniffedUploadValidation#validate_upload_size",
                                   "SniffedUploadValidation#validate_upload_type",
                                   "SniffedUploadValidation#size_only_rule?",
                                   "SniffedUploadValidation#sniffed_type_acceptable?",
                                   "SniffedUploadValidation#validate_sniffed_upload"] do
  include ContentSpecHelpers

  let(:proposal) { build(:project_proposal) }
  let(:text_rule) { { allow: nil, deny: nil, max_size: 100, name_fallback: true } }

  def blob_of(size, filename = "five.txt")
    ActiveStorage::Blob.new(filename: filename, byte_size: size)
  end

  def rule_of(allow: nil, deny: nil, name_fallback: true)
    { allow: allow, deny: deny, name_fallback: name_fallback }
  end

  def check_type(record, upload, blob, rule, attachment: :project_files)
    record.send(:validate_upload_type, attachment, upload, blob, rule)
  end

  def not_allowed(filename, detected_type)
    { error: :upload_type_not_allowed, filename: filename, detected_type: detected_type }
  end

  def type_error_details
    proposal.errors.details[:project_files]
  end

  describe "validate_upload_size" do
    it "accepts a blob exactly at the maximum" do
      proposal.send(:validate_upload_size, :project_files, blob_of(100), 100)
      expect(proposal.errors).to be_empty
    end

    it "refuses a blob one byte over the maximum" do
      proposal.send(:validate_upload_size, :project_files, blob_of(101), 100)
      expect(proposal.errors.details[:project_files])
        .to eq([{ error: :upload_too_large, filename: "five.txt", max_size: "100 Bytes" }])
      expect(proposal.errors.details[:project_files].first[:filename]).to be_a(String)
    end

    it "words the error with the file name and the human-readable maximum in English and French" do
      proposal.send(:validate_upload_size, :project_files, blob_of(3.megabytes, "big.stl"), 2.megabytes)
      expect(I18n.with_locale(:en) { proposal.errors.messages_for(:project_files) })
        .to eq(["big.stl is too large (maximum is 2 MB)"])
      expect(I18n.with_locale(:fr) { proposal.errors.messages_for(:project_files) })
        .to eq(["big.stl est trop volumineux (maximum : 2 MB)"])
    end

    it "adds the error to the attachment that was checked" do
      proposal.send(:validate_upload_size, :photos, blob_of(101), 100)
      expect(proposal.errors.attribute_names).to eq([:photos])
    end
  end

  describe "size_only_rule?" do
    it "is true only when neither allow nor deny is given" do
      expect(proposal.send(:size_only_rule?, nil, nil)).to be(true)
      expect(proposal.send(:size_only_rule?, [/a/], nil)).to be(false)
      expect(proposal.send(:size_only_rule?, nil, [/a/])).to be(false)
      expect(proposal.send(:size_only_rule?, [/a/], [/b/])).to be(false)
    end

    it "treats an empty list as a rule that was given" do
      expect(proposal.send(:size_only_rule?, [], nil)).to be(false)
      expect(proposal.send(:size_only_rule?, nil, [])).to be(false)
    end
  end

  describe "validate_upload_type" do
    it "never reads or sniffs the file for a size-only rule" do
      expect(proposal).not_to receive(:sniff_upload)
      expect(proposal).not_to receive(:upload_leading_bytes)
      proposal.send(:validate_upload_type, :project_files, Object.new, blob_of(5), text_rule)
      expect(proposal.errors).to be_empty
      expect(proposal.send(:sniffed_upload_types)).to be_empty
    end

    it "sniffs once per blob, with the filename only when the rule falls back on it" do
      blob = blob_of(5, "note.txt")
      upload = content_named_upload("note.txt", content: "hello")
      rule = rule_of(deny: [%r{\Aimage/}])
      expect(proposal).to receive(:sniff_upload).with(upload, blob, true).once.and_call_original
      2.times { check_type(proposal, upload, blob, rule) }
      expect(proposal.send(:sniffed_upload_types)[blob]).to eq("text/plain")
      expect(proposal.errors).to be_empty
    end

    it "passes name_fallback false through to the sniff" do
      blob = blob_of(5)
      expect(proposal).to receive(:sniff_upload).with(anything, blob, false).and_return("text/plain")
      check_type(proposal, Object.new, blob, rule_of(allow: [%r{\Atext/}], name_fallback: false))
    end

    it "refuses a denied type and reports the file name and the detected type" do
      upload = content_named_upload("evil.exe", content: "MZ#{"\x00" * 200}")
      blob = blob_of(200, "evil.exe")
      check_type(proposal, upload, blob, rule_of(deny: described_class::DANGEROUS_FILE_TYPES), attachment: :photos)
      expect(proposal.errors.details[:photos])
        .to eq([{ error: :upload_type_not_allowed, filename: "evil.exe", detected_type: "application/x-dosexec" }])
      expect(proposal.errors.details[:photos].first[:filename]).to be_a(String)
    end

    it "refuses a type outside the allow list" do
      upload = content_named_upload("a.txt", content: "hello")
      check_type(proposal, upload, blob_of(5, "a.txt"), rule_of(allow: [%r{\Aimage/}]))
      expect(type_error_details).to eq([not_allowed("a.txt", "text/plain")])
    end

    it "words an unreadable file as unreadable in the language of the request" do
      blob = blob_of(5, "gone.txt")
      rule = { allow: [%r{\Atext/}], deny: nil, name_fallback: true }
      I18n.with_locale(:en) { check_type(proposal, Object.new, blob, rule) }
      expect(type_error_details).to eq([not_allowed("gone.txt", "unreadable")])
      expect(I18n.with_locale(:en) { proposal.errors.messages_for(:project_files) })
        .to eq(["gone.txt has a file type that is not allowed (unreadable)"])
      other = build(:project_proposal)
      I18n.with_locale(:fr) { check_type(other, Object.new, blob, rule) }
      expect(I18n.with_locale(:fr) { other.errors.messages_for(:project_files) })
        .to eq(["gone.txt a un type de fichier non autorisé (illisible)"])
    end

    it "accepts an allowed type without an error" do
      upload = content_named_upload("a.txt", content: "hello")
      check_type(proposal, upload, blob_of(5, "a.txt"), rule_of(allow: [%r{\Atext/}]))
      expect(proposal.errors).to be_empty
    end
  end

  describe "sniffed_type_acceptable?" do
    def acceptable?(sniffed, allow, deny)
      proposal.send(:sniffed_type_acceptable?, sniffed, allow, deny)
    end

    it "accepts anything, even nothing sniffed, for a size-only rule" do
      expect(acceptable?(nil, nil, nil)).to be(true)
      expect(acceptable?("application/x-dosexec", nil, nil)).to be(true)
    end

    it "refuses a nil sniffed type when there is a rule" do
      expect(acceptable?(nil, [%r{\Atext/}], nil)).to be(false)
      expect(acceptable?(nil, nil, [%r{\Atext/}])).to be(false)
    end

    it "accepts a type on the allow list, as a single pattern or a list" do
      expect(acceptable?("text/plain", [%r{\Atext/}], nil)).to be(true)
      expect(acceptable?("text/plain", %r{\Atext/}, nil)).to be(true)
      expect(acceptable?("text/plain", [%r{\Aimage/}, "text/plain"], nil)).to be(true)
    end

    it "refuses a type missing from the allow list" do
      expect(acceptable?("text/plain", [%r{\Aimage/}], nil)).to be(false)
      expect(acceptable?("text/plain", [], nil)).to be(false)
    end

    it "refuses a denied type and accepts one not denied, as a single pattern or a list" do
      expect(acceptable?("text/html", nil, [%r{\Atext/html\z}])).to be(false)
      expect(acceptable?("text/html", nil, %r{\Atext/html\z})).to be(false)
      expect(acceptable?("text/plain", nil, [%r{\Atext/html\z}])).to be(true)
      expect(acceptable?("text/plain", nil, [])).to be(true)
    end

    it "refuses a type that is allowed but also denied" do
      expect(acceptable?("text/html", [%r{\Atext/}], [%r{\Atext/html\z}])).to be(false)
      expect(acceptable?("text/plain", [%r{\Atext/}], [%r{\Atext/html\z}])).to be(true)
    end
  end

  describe "validate_sniffed_upload" do
    let(:rule) { { allow: nil, deny: [%r{\Aapplication/x-dosexec\z}], max_size: 4, name_fallback: true } }

    it "checks the size, then the type, of each new upload with the rule's maximum" do
      proposal.photos.attach(content_named_upload("a.txt", content: "hello"))
      change = proposal.attachment_changes["photos"]
      blob = change.blobs.first
      expect(proposal).to receive(:validate_upload_size).with(:photos, blob, 4).ordered
      expect(proposal).to receive(:validate_upload_type).with(:photos, change.attachables.first, blob, rule).ordered
      proposal.send(:validate_sniffed_upload, :photos, rule)
    end

    it "calls a callable maximum" do
      proposal.photos.attach(content_named_upload("a.txt", content: "hello"))
      callable = rule.merge(max_size: -> { 3 })
      expect(proposal).to receive(:validate_upload_size).with(:photos, anything, 3)
      allow(proposal).to receive(:validate_upload_type)
      proposal.send(:validate_sniffed_upload, :photos, callable)
    end

    it "reports both the size and the type of one refused upload" do
      proposal.photos.attach(content_named_upload("evil.exe", content: "MZ#{"\x00" * 200}"))
      proposal.send(:validate_sniffed_upload, :photos, rule)
      expect(proposal.errors.details[:photos].pluck(:error)).to eq(%i[upload_too_large upload_type_not_allowed])
    end

    it "skips a blob already attached under this policy and still checks the uploads after it" do
      saved = create(:project_proposal)
      saved.project_files.attach(content_named_upload("a.txt", content: "hello"))
      held = saved.reload.project_files.first.blob
      fresh = blob_of(5, "new.txt")
      allow(saved).to receive(:new_uploads_for).with(:project_files).and_return([[held, held], [fresh, fresh]])
      expect(saved).to receive(:validate_upload_size).with(:project_files, fresh, 4).once
      expect(saved).to receive(:validate_upload_type).with(:project_files, fresh, fresh, rule).once
      saved.send(:validate_sniffed_upload, :project_files, rule)
    end

    it "does nothing when there is no new upload" do
      expect(proposal).not_to receive(:validate_upload_size)
      proposal.send(:validate_sniffed_upload, :photos, rule)
    end
  end
end
