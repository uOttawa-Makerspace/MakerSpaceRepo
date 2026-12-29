# frozen_string_literal: true

require "rails_helper"

RSpec.describe Repository::ZipCache do
  let(:dir) { Pathname(Dir.mktmpdir("zipcache")) }
  let(:big_free) { 100 * described_class::GIGABYTE }

  before do
    allow(described_class).to receive(:free_bytes).and_return(big_free)
  end

  after do
    FileUtils.rm_rf(dir.to_s)
  end

  def make_zip(name, bytes, used:)
    file = dir.join(name)
    File.binwrite(file, "x" * bytes)
    File.utime(used, Time.now - 1.hour, file)
    file
  end

  def age(file, by)
    t = Time.now - by
    File.utime(t, t, file)
    file
  end

  describe "#make_room" do
    it "removes the least recently used zip when the cap is exceeded" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_CACHE_MAX_BYTES" => "300"))
      oldest = make_zip("makerepo_1.zip", 100, used: Time.now - 3.hours)
      middle = make_zip("makerepo_2.zip", 100, used: Time.now - 2.hours)
      newest = make_zip("makerepo_3.zip", 100, used: Time.now - 1.hour)
      expect(described_class.new(nil, directory: dir).make_room(100, capped: true)).to be(true)
      expect([oldest.exist?, middle.exist?, newest.exist?]).to eq([false, true, true])
    end

    it "with low disk evicts the oldest of three zips first and stops as soon as there is room" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_MIN_FREE_BYTES" => "1000"))
      allow(described_class).to receive(:free_bytes).and_return(800)
      zips = [3, 2, 1].map { |hours| make_zip("makerepo_#{hours}.zip", 150, used: Time.now - hours.hours) }
      cache = described_class.new(nil, directory: dir)
      expect(cache.make_room(0, capped: true)).to be(true)
      expect(zips.map(&:exist?)).to eq([false, false, true])
    end

    it "still evicts down to the cap when the free space cannot be read" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_CACHE_MAX_BYTES" => "250"))
      allow(described_class).to receive(:free_bytes).and_raise(described_class::UnreadableSpace)
      oldest = make_zip("makerepo_1.zip", 100, used: 3.hours.ago.to_time)
      newer = [2, 1].map { |hours| make_zip("makerepo_#{4 - hours}.zip", 100, used: hours.hours.ago.to_time) }
      expect(described_class.new(nil, directory: dir).make_room(50, capped: true)).to be(true)
      expect([oldest, *newer].map(&:exist?)).to eq([false, true, true])
    end

    it "evicts nothing and reports when df output is garbled" do
      allow(described_class).to receive(:free_bytes).and_call_original
      allow(Open3).to receive(:capture2).and_return(["Filesystem 1024-blocks Used Available\n/dev/x 100 50 -\n", instance_double(Process::Status, success?: true)])
      zip = make_zip("makerepo_1.zip", 50, used: Time.now - 1.hour)
      expect(Rails.error).to receive(:report).with(instance_of(described_class::UnreadableSpace), anything).at_least(:once)
      expect(described_class.new(nil, directory: dir).make_room(0, capped: true)).to be(true)
      described_class.cleanup!(directory: dir)
      expect(zip).to exist
    end

    it "does not evict a zip used a moment ago" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_MIN_FREE_BYTES" => "1000"))
      allow(described_class).to receive(:free_bytes).and_return(0)
      zip = make_zip("makerepo_1.zip", 50, used: Time.now - 1.minute)
      expect(described_class.new(nil, directory: dir).make_room(0, capped: true)).to be(false)
      expect(zip).to exist
    end

    it "does not evict a zip modified in the last minutes" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_MIN_FREE_BYTES" => "1000"))
      allow(described_class).to receive(:free_bytes).and_return(0)
      fresh = dir.join("makerepo_1.zip").tap { |f| File.write(f, "z") }
      expect(described_class.new(nil, directory: dir).make_room(0, capped: true)).to be(false)
      expect(fresh).to exist
    end

    it "evicts for the free-space floor and reports when it still does not fit" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_MIN_FREE_BYTES" => "1000"))
      allow(described_class).to receive(:free_bytes).and_return(900)
      zip = make_zip("makerepo_1.zip", 50, used: Time.now - 1.hour)
      expect(described_class.new(nil, directory: dir).make_room(0, capped: true)).to be(false)
      expect(zip).not_to exist
    end

    it "ignores the cap for a zip that is not kept" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_CACHE_MAX_BYTES" => "10"))
      zip = make_zip("makerepo_1.zip", 100, used: Time.now - 1.hour)
      expect(described_class.new(nil, directory: dir).make_room(500, capped: false)).to be(true)
      expect(zip).to exist
    end
  end

  describe ".write_entries" do
    let(:repository) { create(:repository) }

    def attach(name, content)
      upload = { io: StringIO.new(content), filename: name, content_type: "text/plain" }
      RepoFile.create!(repository: repository, file: upload).file
    end

    def zipped(entries)
      buffer = StringIO.new
      written = nil
      ZipKit::Streamer.open(buffer) { |zip| written = described_class.write_entries(zip, entries) }
      names = []
      Zip::File.open_buffer(StringIO.new(buffer.string)) { |zip| zip.each { |entry| names << entry.name } }
      [written, names]
    end

    # The S3 SDK is loaded only with the S3 service; hiding it makes these examples behave the same whatever ran before.
    before { hide_const("Aws") }

    it "skips a file that is gone from storage and writes the others" do
      kept = attach("kept.txt", "here")
      gone = attach("gone.txt", "soon gone")
      gone.blob.service.delete(gone.blob.key)
      expect(zipped([["gone.txt", gone], ["kept.txt", kept]])).to eq([1, ["kept.txt"]])
    end

    it "skips a file that S3 reports gone part-way through its download, matching the S3 error by name" do
      stub_const("Aws::S3::Errors::NoSuchKey", Class.new(StandardError))
      kept = attach("kept.txt", "here")
      gone = attach("gone.txt", "first part")
      allow(gone).to receive(:download) do |&block|
        block.call("first part")
        raise Aws::S3::Errors::NoSuchKey, "gone"
      end
      expect(zipped([["gone.txt", gone], ["kept.txt", kept]])).to eq([1, ["kept.txt"]])
    end

    it "lets an error that is not a missing file through unchanged" do
      file = attach("a.txt", "data")
      allow(file).to receive(:download).and_raise(IOError, "boom")
      expect { zipped([["a.txt", file]]) }.to raise_error(IOError, "boom")
    end
  end

  describe ".free_bytes" do
    it "reads the available space of a real directory" do
      allow(described_class).to receive(:free_bytes).and_call_original
      expect(described_class.free_bytes(dir)).to be > 0
    end
  end

  describe ".cleanup!" do
    it "deletes only old partial zips, and keeps valid zips and other files" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_CACHE_MAX_BYTES" => "1000000"))
      old_partial = age(dir.join("makerepo_9.abc.tmp").tap { |f| File.write(f, "p") }, 2.hours)
      new_partial = dir.join("makerepo_8.abc.tmp").tap { |f| File.write(f, "p") }
      valid_zip = age(dir.join("makerepo_7.zip").tap { |f| File.write(f, "z") }, 3.hours)
      other_in_dir = age(dir.join("notes.txt").tap { |f| File.write(f, "n") }, 3.hours)

      described_class.cleanup!(directory: dir)

      expect(old_partial).not_to exist
      expect([new_partial, valid_zip, other_in_dir].map(&:exist?)).to all(be(true))
    end

    it "trims the cache to its cap, least recently used first" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_CACHE_MAX_BYTES" => "150"))
      old = make_zip("makerepo_1.zip", 100, used: Time.now - 2.hours)
      recent = make_zip("makerepo_2.zip", 100, used: Time.now - 1.hour)
      described_class.cleanup!(directory: dir)
      expect([old.exist?, recent.exist?]).to eq([false, true])
    end
  end

  it "is run by the recurring job" do
    expect(described_class).to receive(:cleanup!)
    RepositoryZipCacheCleanupJob.perform_now
  end

  def ago(by) = (Time.current - by).to_time

  describe "settings" do
    def with_env(**values)
      stub_const("ENV", ENV.to_h.except(*values.keys.map(&:to_s)).merge(values.compact.transform_keys(&:to_s)))
    end

    it "keeps the zips under 5 GB with 5 GB free, and builds none larger than 1 GB, unless set" do
      with_env(REPOSITORY_ZIP_CACHE_MAX_BYTES: nil, REPOSITORY_ZIP_MIN_FREE_BYTES: nil,
               REPOSITORY_ZIP_MAX_CACHED_ZIP_BYTES: nil)

      expect([described_class.cache_max_bytes, described_class.min_free_bytes, described_class.max_cached_zip_bytes])
        .to eq([5 * 1024**3, 5 * 1024**3, 1024**3])
    end

    it "reads each limit from its environment variable" do
      with_env(REPOSITORY_ZIP_CACHE_MAX_BYTES: "111", REPOSITORY_ZIP_MIN_FREE_BYTES: "222",
               REPOSITORY_ZIP_MAX_CACHED_ZIP_BYTES: "333")

      expect([described_class.cache_max_bytes, described_class.min_free_bytes, described_class.max_cached_zip_bytes])
        .to eq([111, 222, 333])
    end

    it "uses the default for a value that is not a whole number, instead of failing" do
      with_env(REPOSITORY_ZIP_CACHE_MAX_BYTES: "lots", REPOSITORY_ZIP_MIN_FREE_BYTES: "", 
REPOSITORY_ZIP_MAX_CACHED_ZIP_BYTES: "1.5")

      expect([described_class.cache_max_bytes, described_class.min_free_bytes, described_class.max_cached_zip_bytes])
        .to eq([5 * 1024**3, 5 * 1024**3, 1024**3])
    end
  end

  describe ".directory" do
    it "is tmp/repository_zips of the application" do
      expect(described_class.directory).to eq(Rails.root.join("tmp/repository_zips"))
    end
  end

  describe ".free_bytes (reading df)" do
    let(:ok) { instance_double(Process::Status, success?: true) }
    let(:failed) { instance_double(Process::Status, success?: false) }
    let(:header) { "Filesystem 1024-blocks Used Available Capacity Mounted on\n" }

    before { allow(described_class).to receive(:free_bytes).and_call_original }

    def df(output, status = ok)
      allow(Open3).to receive(:capture2).and_return([output, status])
    end

    it "is the Available column of the last line, in bytes" do
      df("#{header}/dev/a 9000 3000 6000 33% /\n/dev/x 1000 400 600 40% /data\n")

      expect(described_class.free_bytes(dir)).to eq(600 * 1024)
    end

    it "accepts no free space" do
      df("#{header}/dev/x 1000 1000 0 100% /\n")

      expect(described_class.free_bytes(dir)).to eq(0)
    end

    it "refuses when df fails" do
      df("#{header}/dev/x 1000 400 600 40% /\n", failed)

      expect { described_class.free_bytes(dir) }.to raise_error(described_class::UnreadableSpace, "df failed")
    end

    it "refuses output it cannot read, or a negative amount" do
      ["", header, "#{header}/dev/x 1000 400 many 40% /\n", "#{header}/dev/x 1000 400 -5 40% /\n"].each do |output|
        df(output)
        expect { described_class.free_bytes(dir) }
          .to raise_error(described_class::UnreadableSpace, "unexpected df output")
      end
    end
  end

  describe ".cleanup!" do
    it "cleans the cache directory of the application by default" do
      allow(described_class).to receive(:directory).and_return(dir)
      old_partial = age(dir.join("makerepo_9.abc.tmp").tap { |f| File.write(f, "p") }, 2.hours)

      described_class.cleanup!

      expect(old_partial).not_to exist
    end

    it "keeps zips that exactly fill the cap, and removes the least recently used when over it by one byte" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_CACHE_MAX_BYTES" => "200"))
      old = make_zip("makerepo_1.zip", 100, used: ago(2.hours))
      recent = make_zip("makerepo_2.zip", 100, used: ago(1.hour))

      described_class.cleanup!(directory: dir)
      expect([old.exist?, recent.exist?]).to eq([true, true])

      File.binwrite(recent, "x" * 101)
      File.utime(ago(1.hour), ago(1.hour), recent)
      described_class.cleanup!(directory: dir)
      expect([old.exist?, recent.exist?]).to eq([false, true])
    end

    it "keeps zips at exactly the free-space floor and evicts below it" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_MIN_FREE_BYTES" => "1000"))
      zip = make_zip("makerepo_1.zip", 100, used: ago(2.hours))
      allow(described_class).to receive(:free_bytes).and_return(1000)
      described_class.cleanup!(directory: dir)
      expect(zip).to exist

      allow(described_class).to receive(:free_bytes).and_return(999)
      described_class.cleanup!(directory: dir)
      expect(zip).not_to exist
    end

    it "removes no zip when the free space cannot be read, even over the cap" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_CACHE_MAX_BYTES" => "10"))
      allow(described_class).to receive(:free_bytes).and_raise(described_class::UnreadableSpace, "df failed")
      zip = make_zip("makerepo_1.zip", 100, used: ago(2.hours))
      allow(Rails.error).to receive(:report)

      described_class.cleanup!(directory: dir)

      expect(zip).to exist
    end

    it "removes a partial build only when it is a plain file more than an hour old, never what a link points to" do
      now = Time.utc(2026, 3, 4, 12)
      touched = ->(file, time) { file.tap { File.utime(time, time, file) } }
      partial = ->(name, time) { touched.call(dir.join(name).tap { |f| File.write(f, "p") }, time) }
      outside = Pathname(Dir.mktmpdir("outside"))
      target = touched.call(outside.join("precious.dat").tap { |f| File.write(f, "keep me") }, now - 5.hours)
      link = dir.join("makerepo_5.abc.tmp")
      File.symlink(target, link)
      folder = touched.call(dir.join("makerepo_6.abc.tmp").tap(&:mkpath), now - 5.hours)
      exactly_an_hour = partial.call("makerepo_7.abc.tmp", now - 1.hour)
      older = partial.call("makerepo_8.abc.tmp", now - 1.hour - 1.second)

      described_class.cleanup!(now: now, directory: dir)

      expect(File.symlink?(link)).to be(true)
      expect(target.read).to eq("keep me")
      expect(folder).to be_directory
      expect(exactly_an_hour).to exist
      expect(older).not_to exist
    ensure
      FileUtils.rm_rf(outside.to_s)
    end
  end

  describe "#initialize" do
    it "keeps its zips in the cache directory of the application unless given another" do
      allow(described_class).to receive(:directory).and_return(dir)
      repository = create(:repository)

      expect(described_class.new(repository).path).to eq(dir.join("makerepo_#{repository.id}.zip"))
    end

    it "accepts the directory as text" do
      repository = create(:repository)

      expect(described_class.new(repository, directory: dir.to_s).path).to eq(dir.join("makerepo_#{repository.id}.zip"))
    end
  end

  describe "#make_room (unreadable space, floor and use order)" do
    let(:cache) { described_class.new(nil, directory: dir) }

    it "leaves every zip alone when the free space cannot be read and the caller does not evict on that" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_CACHE_MAX_BYTES" => "150"))
      allow(described_class).to receive(:free_bytes).and_raise(described_class::UnreadableSpace, "df failed")
      allow(Rails.error).to receive(:report)
      zip = make_zip("makerepo_1.zip", 100, used: ago(2.hours))

      expect(cache.make_room(100, capped: true, evict_when_unreadable: false)).to be(true)
      expect(zip).to exist
    end

    it "reports unreadable space as a handled warning naming the directory" do
      allow(described_class).to receive(:free_bytes).and_raise(described_class::UnreadableSpace, "df failed")

      expect(Rails.error).to receive(:report)
        .with(instance_of(described_class::UnreadableSpace),
              handled: true, severity: :warning, context: { directory: dir.to_s })

      cache.make_room(0, capped: true)
    end

    it "still evicts for the floor when the caller does not evict on unreadable space" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_MIN_FREE_BYTES" => "1000"))
      allow(described_class).to receive(:free_bytes).and_return(900)
      zip = make_zip("makerepo_1.zip", 200, used: ago(2.hours))

      expect(cache.make_room(0, capped: true, evict_when_unreadable: false)).to be(true)
      expect(zip).not_to exist
    end

    it "counts the bytes needed against the floor, which may be reached exactly" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_MIN_FREE_BYTES" => "1000"))
      allow(described_class).to receive(:free_bytes).and_return(1500)
      zip = make_zip("makerepo_1.zip", 50, used: ago(2.hours))

      expect(cache.make_room(500, capped: false)).to be(true)
      expect(zip).to exist
      expect(cache.make_room(501, capped: false)).to be(true)
      expect(zip).not_to exist
    end

    it "asks for the free space of its own directory" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_MIN_FREE_BYTES" => "1000"))
      allow(described_class).to receive(:free_bytes) { |path| path.to_s == dir.to_s ? 500 : 10_000 }
      zip = make_zip("makerepo_1.zip", 50, used: ago(2.hours))

      expect(cache.make_room(0, capped: false)).to be(false)
      expect(zip).not_to exist
    end

    it "evicts by the time of last use, not by the time of last change" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_CACHE_MAX_BYTES" => "200"))
      used_long_ago = make_zip("makerepo_1.zip", 100, used: ago(3.hours))
      File.utime(ago(3.hours), ago(30.minutes), used_long_ago)
      used_lately = make_zip("makerepo_2.zip", 100, used: ago(20.minutes))
      File.utime(ago(20.minutes), ago(4.hours), used_lately)

      cache.make_room(100, capped: true)

      expect([used_long_ago.exist?, used_lately.exist?]).to eq([false, true])
    end

    it "does not evict a zip that was written in the last minutes, even when it was last used long ago" do
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_MIN_FREE_BYTES" => "1000"))
      allow(described_class).to receive(:free_bytes).and_return(0)
      building = make_zip("makerepo_1.zip", 50, used: ago(3.hours))
      File.utime(ago(3.hours), ago(1.minute), building)

      expect(cache.make_room(0, capped: true)).to be(false)
      expect(building).to exist
    end
  end

  describe "#fetch" do
    let(:repository) { create(:repository) }
    let(:cache_dir) { dir.join("nested", "cache") }
    let(:cache) { described_class.new(repository, directory: cache_dir) }
    let(:zip_path) { cache_dir.join("makerepo_#{repository.id}.zip") }

    def attach(name, content = "data")
      RepoFile.create!(repository: repository, 
file: { io: StringIO.new(content), filename: name, content_type: "text/plain" })
    end

    def zip_contents(path)
      Zip::File.open(path.to_s) { |zip| zip.to_h { |entry| [entry.name, entry.get_input_stream.read] } }
    end

    def remove_from_storage(repo_file)
      repo_file.file.blob.service.delete(repo_file.file.blob.key)
    end

    it "builds a zip of the files in a cache directory that did not exist, and keeps nothing else there" do
      attach("a.txt", "AAA")
      attach("b.txt", "BBB")

      result = cache.fetch

      expect(result.path).to eq(zip_path)
      expect(result.entries).to eq([])
      expect(result).not_to be_empty
      expect(zip_contents(zip_path)).to eq("a.txt" => "AAA", "b.txt" => "BBB")
      expect(cache_dir.children.map { |f| f.basename.to_s }).to eq(["makerepo_#{repository.id}.zip"])
    end

    it "writes the zip under a temporary name first, so a half-written zip is never served" do
      attach("a.txt")
      during = nil
      allow_any_instance_of(ActiveStorage::Blob).to receive(:download).and_wrap_original do |original, *args, &block|
        during = cache_dir.children.map { |f| f.basename.to_s }
        original.call(*args, &block)
      end

      cache.fetch

      expect(during).to match([/\Amakerepo_#{repository.id}\.[0-9a-f]{12}\.tmp\z/])
    end

    it "serves the zip it kept while it is newer than the repository, marking it used without changing it" do
      attach("a.txt", "v1")
      cache.fetch
      long_ago = Time.zone.at(1_000_000).to_time
      kept_mtime = File.mtime(zip_path)
      File.utime(long_ago, kept_mtime, zip_path)

      result = cache.fetch

      expect([result.path, result.entries]).to eq([zip_path, []])
      expect(File.atime(zip_path)).to be_within(1.minute).of(Time.current.to_time)
      expect(File.mtime(zip_path)).to eq(kept_mtime)
    end

    it "builds a new zip when the repository changed after the zip was written" do
      attach("a.txt", "v1")
      cache.fetch
      attach("b.txt", "v2")
      repository.update!(updated_at: ago(-1.minute))

      result = cache.fetch

      expect(result.path).to eq(zip_path)
      expect(zip_contents(zip_path).keys).to contain_exactly("a.txt", "b.txt")
    end

    it "uses the cache directory of the application when none is given" do
      allow(described_class).to receive(:directory).and_return(cache_dir)
      attach("a.txt")

      expect(described_class.new(repository).fetch.path).to eq(zip_path)
    end

    it "builds again when the zip it kept is gone by the time it is marked used" do
      attach("a.txt", "v1")
      cache.fetch
      allow(File).to receive(:utime).and_wrap_original do |original, *args|
        FileUtils.rm_f(zip_path)
        original.call(*args)
      end

      result = cache.fetch

      expect(result.path).to eq(zip_path)
      expect(zip_contents(zip_path)).to eq("a.txt" => "v1")
    end

    it "reads the files and their blobs without a query for each file" do
      3.times { |i| attach("f#{i}.txt") }

      statements = capture_queries { cache.fetch }

      expect(statements.count { |sql| sql.include?('FROM "active_storage_blobs"') }).to eq(1)
    end

    it "removes a stale zip when none of the files can be found any more" do
      gone = attach("a.txt")
      cache.fetch
      remove_from_storage(gone)
      repository.update!(updated_at: ago(-1.minute))

      result = cache.fetch

      expect(result).to be_empty
      expect(result.entries).to eq([])
      expect(zip_path).not_to exist
    end

    it "has nothing to send for a repository without files" do
      result = cache.fetch

      expect([result.path, result.entries]).to eq([nil, []])
      expect(result).to be_empty
    end

    it "leaves out a file that has no attachment, and one that is gone from storage, saying which" do
      attach("kept.txt", "K")
      gone = attach("gone.txt")
      remove_from_storage(gone)
      RepoFile.new(repository: repository).save!(validate: false)
      allow(Rails.logger).to receive(:warn).and_call_original

      cache.fetch

      expect(zip_contents(zip_path)).to eq("kept.txt" => "K")
      expect(Rails.logger).to have_received(:warn)
        .with("Attachment #{gone.file.blob.key} missing in storage, skipping.")
    end

    it "gives a second file of the same name its position as a prefix" do
      attach("same.txt", "one")
      attach("same.txt", "two")

      cache.fetch

      expect(zip_contents(zip_path).keys).to contain_exactly("same.txt", "1_same.txt")
    end

    it "streams the entries and keeps no zip when it would be larger than a zip may be kept, by one byte" do
      attach("a.txt", "abc")
      estimate = 3 + described_class::ENTRY_OVERHEAD

      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_MAX_CACHED_ZIP_BYTES" => (estimate - 1).to_s))
      streamed = cache.fetch
      expect([streamed.path, streamed.entries.map(&:first)]).to eq([nil, ["a.txt"]])
      expect(cache_dir.children).to be_empty

      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_MAX_CACHED_ZIP_BYTES" => estimate.to_s))
      expect(cache.fetch.path).to eq(zip_path)
    end

    it "does not keep a zip larger than the whole cache may hold" do
      attach("a.txt", "abc")
      stub_const("ENV", 
ENV.to_h.merge("REPOSITORY_ZIP_CACHE_MAX_BYTES" => (3 + described_class::ENTRY_OVERHEAD - 1).to_s))

      expect(Rails.error).not_to receive(:report)

      result = cache.fetch

      expect([result.path, result.entries.map(&:first)]).to eq([nil, ["a.txt"]])
      expect(cache_dir.children).to be_empty
    end

    it "streams the entries and reports once when the disk is below the floor and nothing can be evicted" do
      attach("a.txt", "abc")
      allow(described_class).to receive(:free_bytes).and_return(0)

      expect(Rails.error).to receive(:report).once do |error, **options|
        expect(error).to be_a(RuntimeError)
        expect(error.message).to eq("repository zip cache is empty and the disk is below the free-space floor")
        expect(options).to eq(handled: true, severity: :warning,
                              context: { repository_id: repository.id, estimate: 3 + described_class::ENTRY_OVERHEAD })
      end

      result = cache.fetch

      expect([result.path, result.entries.map(&:first)]).to eq([nil, ["a.txt"]])
      expect(cache_dir.children).to be_empty
    end

    it "makes room by removing the zip of another repository" do
      attach("a.txt", "abc")
      stub_const("ENV", ENV.to_h.merge("REPOSITORY_ZIP_CACHE_MAX_BYTES" => (10 * 1024).to_s))
      cache_dir.mkpath
      other = cache_dir.join("makerepo_0.zip")
      File.binwrite(other, "x" * (10 * 1024))
      File.utime(ago(2.hours), ago(2.hours), other)

      expect(cache.fetch.path).to eq(zip_path)
      expect(other).not_to exist
    end

    it "keeps no zip and no leftover when every file vanishes while it is being read" do
      attach("a.txt")
      allow_any_instance_of(ActiveStorage::Blob).to receive(:download).and_raise(ActiveStorage::FileNotFoundError)

      result = cache.fetch

      expect(result).to be_empty
      expect(cache_dir.children).to be_empty
    end

    it "leaves no zip and no leftover when the build fails for another reason" do
      attach("a.txt")
      allow_any_instance_of(ActiveStorage::Blob).to receive(:download).and_raise(IOError, "boom")

      expect { cache.fetch }.to raise_error(IOError, "boom")
      expect(cache_dir.children).to be_empty
    end
  end

  describe ".write_entries (content and log)" do
    let(:repository) { create(:repository) }

    before { hide_const("Aws") }

    def attach(name, content)
      RepoFile.create!(repository: repository, 
file: { io: StringIO.new(content), filename: name, content_type: "text/plain" }).file
    end

    it "streams each file's bytes into the zip, whole" do
      file = attach("big.txt", "x" * 200_000)
      buffer = StringIO.new
      ZipKit::Streamer.open(buffer) { |zip| described_class.write_entries(zip, [["big.txt", file]]) }

      content = nil
      Zip::File.open_buffer(StringIO.new(buffer.string)) { |zip| content = zip.find_entry("big.txt").get_input_stream.read }
      expect(content).to eq("x" * 200_000)
    end

    it "says which file was missing when one vanishes during its download" do
      gone = attach("gone.txt", "soon gone")
      allow(gone).to receive(:download).and_raise(ActiveStorage::FileNotFoundError)
      allow(Rails.logger).to receive(:warn).and_call_original

      ZipKit::Streamer.open(StringIO.new) { |zip| described_class.write_entries(zip, [["gone.txt", gone]]) }

      expect(Rails.logger).to have_received(:warn).with("Attachment #{gone.blob.key} missing in storage, skipping.")
    end
  end
end
