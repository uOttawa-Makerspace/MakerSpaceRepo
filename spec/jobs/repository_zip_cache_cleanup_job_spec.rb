# frozen_string_literal: true

require "rails_helper"

RSpec.describe RepositoryZipCacheCleanupJob, type: :job do
  let(:dir) { Pathname(Dir.mktmpdir("zipcache-job")) }

  before do
    allow(Repository::ZipCache).to receive_messages(directory: dir, free_bytes: 100 * Repository::ZipCache::GIGABYTE)
  end

  after { FileUtils.rm_rf(dir.to_s) }

  def file_aged(name, by:)
    dir.join(name).tap do |file|
      File.binwrite(file, "x")
      File.utime((Time.current - by).to_time, (Time.current - by).to_time, file)
    end
  end

  it "removes a partial zip older than an hour and keeps a recent one and a finished zip" do
    old = file_aged("makerepo_1.zip.tmp", by: 2.hours)
    recent = file_aged("makerepo_2.zip.tmp", by: 5.minutes)
    finished = file_aged("makerepo_3.zip", by: 2.hours)

    described_class.perform_now

    expect([old, recent, finished].map(&:exist?)).to eq([false, true, true])
  end

  it_behaves_like "a job that is safe to run twice" do
    before do
      file_aged("makerepo_1.zip.tmp", by: 2.hours)
      file_aged("makerepo_2.zip", by: 2.hours)
    end

    let(:run_job) { -> { described_class.perform_now } }
    let(:stored_state) { -> { dir.children.map { |file| file.basename.to_s }.sort } }
  end
end
