# frozen_string_literal: true

# A cached repository zip is named after the repository's id, and ids repeat between the databases of parallel test
# processes: each example that writes one gets a cache folder of its own, removed afterwards.
RSpec.shared_context "own zip cache folder" do
  let(:cache_dir) { Pathname(Dir.mktmpdir("repository_zips")) }
  before { allow(Repository::ZipCache).to receive(:directory).and_return(cache_dir) }
  after { FileUtils.rm_rf(cache_dir.to_s) }
end
