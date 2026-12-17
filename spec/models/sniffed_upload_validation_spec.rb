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

# What a record answers for uploads of each size and type, through its own validations. Blob sizes are set in
# memory, so no big file is written.
RSpec.describe SniffedUploadValidation, "size and type outcomes",
               mutant_expression: ["SniffedUploadValidation#upload_violations",
                                   "SniffedUploadValidation#size_only_rule?",
                                   "SniffedUploadValidation#sniffed_type_acceptable?",
                                   "SniffedUploadValidation#validate_sniffed_upload"] do
  include ContentSpecHelpers

  let(:cap) { ProjectProposal::MAX_PROJECT_FILE_SIZE }
  let(:exe) { "MZ#{"\x00" * 200}" }
  let(:proposal) { build(:project_proposal) }

  def sized(record, attachment, size)
    record.attachment_changes[attachment.to_s].blobs.each { |blob| blob.byte_size = size }
    record
  end

  def attach_file(record, attachment, name, content: "hello", size: nil)
    record.public_send(attachment).attach(content_named_upload(name, content: content))
    sized(record, attachment, size) if size
    record
  end

  def details(record, attachment = :project_files)
    record.errors.details[attachment]
  end

  describe "size" do
    it "accepts a file exactly at the maximum" do
      attach_file(proposal, :project_files, "at.txt", size: cap)
      expect(proposal).to be_valid
    end

    it "refuses a file one byte over the maximum, naming the file and the maximum" do
      attach_file(proposal, :project_files, "over.txt", size: cap + 1)
      expect(proposal).not_to be_valid
      expect(details(proposal)).to eq([{ error: :upload_too_large, filename: "over.txt", max_size: "100 MB" }])
      expect(details(proposal).first[:filename]).to be_a(String)
      expect(proposal.errors.attribute_names).to eq([:project_files])
    end

    it "words the refusal in English and French" do
      attach_file(proposal, :project_files, "over.txt", size: cap + 1)
      proposal.valid?
      expect(I18n.with_locale(:en) { proposal.errors.messages_for(:project_files) })
        .to eq(["over.txt is too large (maximum is 100 MB)"])
      expect(I18n.with_locale(:fr) { proposal.errors.messages_for(:project_files) })
        .to eq(["over.txt est trop volumineux (maximum : 100 MB)"])
    end

    it "uses a fixed maximum as well as a callable one" do
      attach_file(proposal, :photos, "p.png", size: SniffedUploadValidation::IMAGE_MAX_SIZE + 1)
      expect(proposal).not_to be_valid
      expect(details(proposal, :photos)).to eq([{ error: :upload_too_large, filename: "p.png", max_size: "10 MB" }])
    end
  end

  describe "a rule without allow or deny (size only)" do
    it "accepts content that would fail sniffing, and reads nothing from the file" do
      attach_file(proposal, :photos, "run.exe", content: exe)
      expect(proposal).to be_valid
      expect(proposal.send(:sniffed_upload_types)).to be_empty
    end

    it "still refuses an over-size file" do
      attach_file(proposal, :photos, "run.exe", content: exe, size: SniffedUploadValidation::IMAGE_MAX_SIZE + 1)
      expect(proposal).not_to be_valid
      expect(details(proposal, :photos).pluck(:error)).to eq([:upload_too_large])
    end
  end

  describe "type" do
    it "refuses a denied type, naming the file and the detected type" do
      attach_file(proposal, :project_files, "evil.exe", content: exe)
      expect(proposal).not_to be_valid
      expect(details(proposal))
        .to eq([{ error: :upload_type_not_allowed, filename: "evil.exe", detected_type: "application/x-dosexec" }])
      expect(details(proposal).first[:filename]).to be_a(String)
    end

    it "accepts a type that is not denied" do
      attach_file(proposal, :project_files, "ok.txt")
      expect(proposal).to be_valid
    end

    it "refuses a type outside the allow list, taking the bytes and not the file name" do
      user = build(:user)
      user.avatar.attach(content_named_upload("photo.png", content: "just some text", type: "image/png"))
      expect(user).not_to be_valid
      expect(details(user, :avatar))
        .to eq([{ error: :upload_type_not_allowed, filename: "photo.png", detected_type: "application/octet-stream" }])
    end

    it "words an unreadable file as unreadable in the language of the request" do
      tf = Tempfile.new("sniff")
      tf.write("hello")
      tf.flush
      proposal.project_files.attach(io: tf, filename: "gone.txt", content_type: "text/plain")
      tf.close
      I18n.with_locale(:fr) { proposal.valid? }
      expect(details(proposal).first).to include(filename: "gone.txt", detected_type: "illisible")
      expect(I18n.with_locale(:fr) { proposal.errors.messages_for(:project_files) })
        .to eq(["gone.txt a un type de fichier non autorisé (illisible)"])
    ensure
      tf&.close!
    end

    it "reports the size and the type of one refused file" do
      attach_file(proposal, :project_files, "evil.exe", content: exe, size: cap + 1)
      proposal.valid?
      expect(details(proposal).pluck(:error)).to eq(%i[upload_too_large upload_type_not_allowed])
    end
  end

  describe "allow and deny lists of a rule" do
    def problems(allow:, deny:, content: "hello", name: "a.txt")
      rule = { allow: allow, deny: deny, max_size: 1.megabyte, name_fallback: true, if: nil, unless: nil }
      allow(proposal).to receive(:sniffed_upload_rules).and_return(project_files: [rule])
      proposal.sniffed_upload_problems(:project_files, content_named_upload(name, content: content))
    end

    it "accepts any type for a rule with neither list" do
      expect(problems(allow: nil, deny: nil, content: exe, name: "a.exe")).to be_empty
    end

    it "accepts an unreadable file for a rule with neither list" do
      rule = { allow: nil, deny: nil, max_size: 1.megabyte, name_fallback: true, if: nil, unless: nil }
      allow(proposal).to receive(:sniffed_upload_rules).and_return(project_files: [rule])
      expect(proposal.sniffed_upload_problems(:project_files, Object.new)).to be_empty
    end

    it "refuses everything when an empty list is given, since a list was given" do
      expect(problems(allow: [], deny: nil)).not_to be_empty
      expect(problems(allow: nil, deny: [])).to be_empty
    end

    it "accepts a type on the allow list given as a pattern, a list or a string" do
      expect(problems(allow: %r{\Atext/}, deny: nil)).to be_empty
      expect(problems(allow: [%r{\Aimage/}, "text/plain"], deny: nil)).to be_empty
      expect(problems(allow: [%r{\Aimage/}], deny: nil).first).to include("not allowed")
    end

    it "refuses a denied type, given as a pattern or a list, and accepts one not denied" do
      expect(problems(allow: nil, deny: %r{\Atext/plain\z})).not_to be_empty
      expect(problems(allow: nil, deny: [%r{\Atext/plain\z}])).not_to be_empty
      expect(problems(allow: nil, deny: [%r{\Atext/html\z}])).to be_empty
    end

    it "refuses a type that is allowed but also denied" do
      expect(problems(allow: [%r{\Atext/}], deny: [%r{\Atext/plain\z}])).not_to be_empty
      expect(problems(allow: [%r{\Atext/}], deny: [%r{\Atext/html\z}])).to be_empty
    end
  end

  describe "files the record already holds" do
    let(:saved) { create(:project_proposal) }

    before do
      saved.project_files.attach(content_named_upload("held.txt", content: "hello"))
      saved.reload.project_files.first.blob.update!(byte_size: cap * 3)
    end

    it "stays valid with a stored file over the maximum" do
      expect(saved.reload).to be_valid
    end

    it "keeps the held file and still refuses a new over-size file offered beside it" do
      held = saved.reload.project_files.first.blob
      saved.project_files = [held.signed_id, content_named_upload("new.txt", content: "hello")]
      saved.attachment_changes["project_files"].blobs.last.byte_size = cap + 1
      expect(saved).not_to be_valid
      expect(details(saved)).to eq([{ error: :upload_too_large, filename: "new.txt", max_size: "100 MB" }])
    end
  end
end

# What a record answers for an incoming upload (not yet attached) through sniffed_upload_problems: the same size
# and type rules as the stored-blob validations above, worded as plain messages.
RSpec.describe SniffedUploadValidation, "incoming upload outcomes",
               mutant_expression: ["SniffedUploadValidation#upload_violations",
                                   "SniffedUploadValidation#upload_size",
                                   "SniffedUploadValidation#sniffed_upload_problems"] do
  include ContentSpecHelpers

  let(:cap) { ProjectProposal::MAX_PROJECT_FILE_SIZE }
  let(:exe) { "MZ#{"\x00" * 200}" }
  let(:proposal) { build(:project_proposal) }

  def rule(**overrides)
    { allow: nil, deny: nil, max_size: 1.megabyte, name_fallback: true, if: nil, unless: nil }.merge(overrides)
  end

  def problems_for(upload, *rules, locale: :en)
    allow(proposal).to receive(:sniffed_upload_rules).and_return(project_files: rules)
    I18n.with_locale(locale) { proposal.sniffed_upload_problems(:project_files, upload) }
  end

  def sized_upload(name, size, content: "hello")
    upload = content_named_upload(name, content: content)
    allow(upload).to receive(:size).and_return(size)
    upload
  end

  it "accepts a file exactly at the maximum and refuses one byte over, naming the file and the maximum" do
    expect(problems_for(sized_upload("at.txt", 100.megabytes), rule(max_size: -> { cap }))).to be_empty
    expect(problems_for(sized_upload("over.txt", 100.megabytes + 1), rule(max_size: -> { cap })))
      .to eq(["over.txt is too large (maximum is 100 MB)"])
  end

  it "words the size refusal in French" do
    expect(problems_for(sized_upload("over.txt", cap + 1), rule(max_size: cap), locale: :fr))
      .to eq(["over.txt est trop volumineux (maximum : 100 MB)"])
  end

  it "does not call an upload without a size too large" do
    upload = Class.new { attr_reader :original_filename, :tempfile }.new
    upload.instance_variable_set(:@original_filename, "nosize.txt")
    upload.instance_variable_set(:@tempfile, StringIO.new("hello"))
    expect(problems_for(upload, rule(max_size: 1))).to be_empty
  end

  it "reports the size, then the type, of one refused file" do
    upload = sized_upload("evil.exe", cap + 1, content: exe)
    expect(problems_for(upload, rule(max_size: cap, deny: [/dosexec/])))
      .to eq(["evil.exe is too large (maximum is 100 MB)",
              "evil.exe has a file type that is not allowed (application/x-dosexec)"])
  end

  it "limits only the size for a rule with neither list, whatever the content" do
    expect(problems_for(content_named_upload("run.exe", content: exe), rule)).to be_empty
    expect(problems_for(sized_upload("run.exe", 2.megabytes, content: exe), rule))
      .to eq(["run.exe is too large (maximum is 1 MB)"])
  end

  it "words an unreadable upload as unreadable in the language of the request" do
    expect(problems_for(Object.new, rule(deny: [/x/])).first).to end_with("(unreadable)")
    expect(problems_for(Object.new, rule(deny: [/x/]), locale: :fr).first).to end_with("(illisible)")
  end

  it "names an upload without a file name after its class" do
    expect(problems_for(Object.new, rule(allow: [/x/])))
      .to eq(["Object has a file type that is not allowed (unreadable)"])
  end

  it "refuses a type outside the allow list and a type on the deny list, and accepts the rest" do
    upload = content_named_upload("a.txt")
    refused = ["a.txt has a file type that is not allowed (text/plain)"]
    expect(problems_for(upload, rule(allow: [%r{\Aimage/}]))).to eq(refused)
    expect(problems_for(upload, rule(deny: [%r{\Atext/}]))).to eq(refused)
    expect(problems_for(upload, rule(allow: [%r{\Atext/}], deny: [%r{\Aimage/}]))).to be_empty
  end

  it "takes the file name into the type unless the rule has no name fallback" do
    upload = content_named_upload("part.stl", content: "solid x")
    stl = problems_for(upload, rule(allow: [%r{\Amodel/x\.stl-binary\z}]))
    bytes_only = problems_for(upload, rule(allow: [%r{\Amodel/x\.stl-binary\z}], name_fallback: false))
    expect(stl).to be_empty
    expect(bytes_only).to eq(["part.stl has a file type that is not allowed (application/octet-stream)"])
  end

  it "applies only the rules whose conditions hold, and lists one message once" do
    upload = sized_upload("big.txt", 2.megabytes)
    expect(problems_for(upload, rule(if: -> { false }))).to be_empty
    expect(problems_for(upload, rule(unless: -> { true }))).to be_empty
    expect(problems_for(upload, rule, rule(name_fallback: false))).to eq(["big.txt is too large (maximum is 1 MB)"])
  end
end
