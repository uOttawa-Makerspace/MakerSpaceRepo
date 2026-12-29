# frozen_string_literal: true

require "rails_helper"
require "open3"

# bin/coverage_collate merges the coverage of all test processes; CI's coverage job asks it for the floor too. It runs
# here on the made-up results of one process, for a file of its own.
RSpec.describe "The coverage floor" do
  let(:root) { File.realpath(Dir.mktmpdir) }

  before do
    %w[bin app/models coverage/1].each { |dir| FileUtils.mkdir_p(File.join(root, dir)) }
    FileUtils.cp(Rails.root.join("bin/coverage_collate"), File.join(root, "bin"))
  end

  after { FileUtils.remove_entry(root) }

  # `lines` of 1,000 lines and `branches` of two branches are covered.
  def collate(*args, lines: 1_000, branches: 2)
    file = File.join(root, "app/models/shop.rb")
    File.write(file, "total = 1\n" * 1_000)
    paths = { "[:then, 1, 1, 0, 1, 5]" => 1, "[:else, 2, 1, 0, 1, 5]" => branches - 1 }
    covered = { lines: Array.new(1_000) { |line| line < lines ? 1 : 0 }, branches: { "[:if, 0, 1, 0, 1, 5]" => paths } }
    File.write(File.join(root, "coverage/1/.resultset.json"),
               { "rspec-1" => { coverage: { file => covered }, timestamp: Time.now.to_i } }.to_json)
    Open3.capture2e(RbConfig.ruby, "bin/coverage_collate", *args, chdir: root)
  end

  it "passes at the floor" do
    output, status = collate("--floor", lines: 996)

    expect(output).to include("Line coverage: 996 / 1000 (99.60%)")
    expect(status.exitstatus).to eq(0)
  end

  it "fails when fewer lines are covered, and says how many are expected" do
    output, status = collate("--floor", lines: 995)

    expect(output).to include("Line coverage (99.50%) is below the expected minimum coverage (99.60%)")
    expect(status.exitstatus).to eq(2)
  end

  it "fails when fewer branches are covered, though every line is" do
    output, status = collate("--floor", branches: 1)

    expect(output).to include("Branch coverage (50.00%) is below the expected minimum coverage (97.90%)")
    expect(status.exitstatus).to eq(2)
  end

  it "fails when no result can be read" do
    File.write(File.join(root, "coverage/1/.resultset.json"), "{}")
    output, status = Open3.capture2e(RbConfig.ruby, "bin/coverage_collate", "--floor", chdir: root)

    expect(output).to include("no result could be read")
    expect(status.exitstatus).to eq(1)
  end

  it "asks nothing of a part of the suite" do
    expect(collate(lines: 10, branches: 1).last.exitstatus).to eq(0)
  end
end
