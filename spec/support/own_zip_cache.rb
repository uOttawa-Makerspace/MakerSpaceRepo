# frozen_string_literal: true

# A cached repository zip is named after the repository's id, and ids repeat between the databases of parallel test
# processes: each example that writes one gets a cache folder of its own, removed afterwards. Whether a zip is kept
# does not depend on the disk of the machine running the spec.
RSpec.shared_context "own zip cache folder" do
  let(:cache_dir) { Pathname(Dir.mktmpdir("repository_zips")) }
  before do
    allow(Repository::ZipCache).to receive(:directory).and_return(cache_dir)
    allow(Repository::ZipCache).to receive(:free_bytes).and_return(100 * Repository::ZipCache::GIGABYTE)
  end
  after { FileUtils.rm_rf(cache_dir.to_s) }
end
