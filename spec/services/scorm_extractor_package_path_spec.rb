# frozen_string_literal: true

require "rails_helper"

# One zip entry's path as the extractor reads it: its decoded name, whether it escapes the package folder, whether
# it is operating system junk, and how it is shown in a message (the extractor specs run whole archives through it).
RSpec.describe ScormExtractor::PackagePath do
  let(:entry_class) { Struct.new(:name, :extra) }

  def path(name, extra: {})
    described_class.new(entry_class.new(name, extra))
  end

  describe "#name" do
    it "reads valid UTF-8 as it is, normalised to NFC, and leaves the entry's own name alone" do
      entry = entry_class.new(+"café.html", {})

      decoded = described_class.new(entry).name

      expect(decoded).to eq("café.html")
      expect(decoded.encoding).to eq(Encoding::UTF_8)
      expect(entry.name.encoding).to eq(Encoding::UTF_8)
      expect(entry.name.bytes).to eq("café.html".bytes)
    end

    it "reads bytes that are not UTF-8 in the zip format's legacy code page, as UTF-8 text" do
      entry = entry_class.new(+"caf\x82.html".b, {})

      decoded = described_class.new(entry).name

      expect(decoded).to eq("café.html")
      expect(decoded.encoding).to eq(Encoding::UTF_8)
      expect(entry.name.bytes).to eq("caf\x82.html".b.bytes)
    end
  end

  describe "#name of an entry whose bytes are not valid UTF-8 but are tagged as UTF-8" do
    it "is read in the legacy code page without changing the entry" do
      entry = entry_class.new(+"caf\x82.html", {})

      expect(described_class.new(entry).name).to eq("café.html")
      expect(entry.name.encoding).to eq(Encoding::UTF_8)
      expect(entry.name.bytes).to eq([99, 97, 102, 0x82, 46, 104, 116, 109, 108])
    end
  end

  describe "#segments" do
    it "drops empty and current-folder parts, keeping the rest in order" do
      expect(path("./a//b/./c.html").segments).to eq(%w[a b c.html])
      expect(path("./").segments).to eq([])
    end
  end

  describe "#unsafe?" do
    it "is true for a name that starts at the root or climbs out of the folder" do
      expect(%w[/evil.html ../evil.html a/../../evil.html a/b/..].map { |name| path(name).unsafe? }).to all(be(true))
    end

    it "is true for control characters of any kind in any part, including tab and line breaks" do
      names = ["a/b\tc.html", "a\nb/c.html", "a/b\u000Bc.html", "a/\u0001.html", "a/b\u200E.html", "a/\u2028.html"]

      expect(names.map { |name| path(name).unsafe? }).to all(be(true))
    end

    it "is false for ordinary names, the Finder's Icon file, and joiners some scripts need" do
      names = ["a/b/c.html", "Icon\r", "sub/Icon\r", "a/\u0645\u200C\u06A9.css", "a/\u{1F468}\u200D\u{1F4BB}.css", 
"a b/c d.html"]

      expect(names.map { |name| path(name).unsafe? }).to all(be(false))
    end
  end

  describe "#non_content?" do
    it "is true for a name with nothing in it, dot files and folders, and operating system metadata" do
      names = ["./", "/", ".DS_Store", "a/.hidden/b.js", "__MACOSX/._a.html", "a/__MACOSX/b", "Icon\r", "a/Icon\r",
               "a/..b"]

      expect(names.map { |name| path(name).non_content? }).to all(be(true))
    end

    it "is false for ordinary files, and for a climb out of the folder (that is unsafe, not junk)" do
      expect(["a/b.html", "a/b.c.html", "../a.html", "a/../b.html"].map { |name| path(name).non_content? })
        .to eq([false, false, false, false])
    end
  end

  describe "#rooted" do
    it "drops the package's root folder, and keeps a path outside it as it is" do
      expect(path("pkg/sub/a.html").rooted(%w[pkg])).to eq(%w[sub a.html])
      expect(path("other/a.html").rooted(%w[pkg])).to eq(%w[other a.html])
      expect(path("a.html").rooted([])).to eq(%w[a.html])
      expect(path("pkg").rooted(%w[pkg sub])).to eq(%w[pkg])
    end
  end

  describe "#display" do
    it "shows a name with every control character replaced by a question mark" do
      expect(path("a/\u0001b\u202Ec\u0007.html").display).to eq("a/?b?c?.html")
    end

    it "keeps 120 characters and shortens a longer name to 120 with an ellipsis" do
      exactly = "a/#{'b' * 118}"

      expect(path(exactly).display).to eq(exactly)
      expect(path("#{exactly}c").display).to eq("#{exactly[0, 117]}...")
      expect(path("#{exactly}c").display.length).to eq(120)
    end
  end

  describe "a Unicode Path field of one byte" do
    it "is used: the shortest name the field can carry" do
      raw = "legacy.html"
      field_data = [1, Zlib.crc32(raw), "a"].pack("CVa")
      extra = Struct.new(:to_c_dir_bin, :to_local_bin).new([0x7075, field_data.bytesize].pack("vv") + field_data, "")

      expect(path(raw, extra: { unknown: extra }).name).to eq("a")
    end

    it "stops at a truncated field header of three bytes" do
      extra = Struct.new(:to_c_dir_bin, :to_local_bin).new("\x75\x70\x01".b, "")

      expect(path("legacy.html", extra: { unknown: extra }).name).to eq("legacy.html")
    end
  end
end
