# frozen_string_literal: true

require "rails_helper"

# The Info-ZIP Unicode Path extra field lookup of one zip entry, read directly from the extra bytes
# (the extractor specs cover it through whole archives).
RSpec.describe ScormExtractor::PackagePath, "#unicode_path" do
  let(:extra_class) { Struct.new(:to_c_dir_bin, :to_local_bin) }
  let(:entry_class) { Struct.new(:extra) }
  let(:raw) { "legacy.html" }
  let(:utf8) { "ünï.html" }

  def field(name = utf8, id: 0x7075, version: 1, crc: Zlib.crc32(raw))
    data = [version, crc].pack("CV") + name.b
    [id, data.bytesize].pack("vv") + data
  end

  def unicode_path(central = "", local = "")
    entry = entry_class.new({ unknown: extra_class.new(central.b, local.b) })
    described_class.allocate.send(:unicode_path, entry, raw)
  end

  it "has no name when the entry has no unknown extra fields" do
    expect(described_class.allocate.send(:unicode_path, entry_class.new({}), raw)).to be_nil
  end

  it "has no name when neither extra block holds a field" do
    expect(unicode_path).to be_nil
  end

  it "reads the name from the central directory block" do
    expect(unicode_path(field)).to eq(utf8)
  end

  it "reads the name from the local block when the central block has none" do
    expect(unicode_path("", field)).to eq(utf8)
  end

  it "skips fields of other kinds to reach the Unicode Path field" do
    other = field("ignored", id: 0x1234)
    expect(unicode_path(other + other + field)).to eq(utf8)
  end

  it "ignores a field of another version" do
    expect(unicode_path(field(version: 2))).to be_nil
  end

  it "ignores a field whose CRC does not match the header name" do
    expect(unicode_path(field(crc: 1))).to be_nil
  end

  it "ignores a field with no name bytes" do
    expect(unicode_path(field(""))).to be_nil
  end

  it "ignores a name that is not valid UTF-8 and uses a later valid one" do
    bad = field("\xFF\xFE".b)
    expect(unicode_path(bad)).to be_nil
    expect(unicode_path(bad + field)).to eq(utf8)
    expect(unicode_path(bad, field)).to eq(utf8)
  end

  it "stops at a truncated field header" do
    expect(unicode_path([0x7075].pack("v"))).to be_nil
    expect(unicode_path(field[0, 6])).to be_nil
  end

  it "returns the name of the first matching field" do
    expect(unicode_path(field("a.html") + field)).to eq("a.html")
  end
end
