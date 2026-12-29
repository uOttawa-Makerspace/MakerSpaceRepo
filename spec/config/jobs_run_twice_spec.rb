# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("spec/support/run_twice_example_scan")

# Jobs are safe to run twice (AGENTS.md, "Work that can run twice"). Every class under app/jobs has its own spec file
# (spec/jobs/<class name>_spec.rb) that uses the shared example "a job that is safe to run twice"
# (spec/support/safe_to_run_twice.rb), unless it is listed in spec/config/jobs_run_twice.yml with a reason. The list
# only shrinks: an entry that no longer applies fails.
RSpec.describe "Jobs run twice guard" do
  let(:allowlist) { YAML.safe_load_file(Rails.root.join("spec/config/jobs_run_twice.yml"), symbolize_names: true) }
  let(:listed) { allowlist.map { |entry| entry[:job] } }

  # Every job class defined under app/jobs, found through Rails.
  let(:jobs) do
    Rails.application.eager_load!
    root = Rails.root.join("app/jobs").to_s
    ActiveJob::Base.descendants.select { |job| job.name && defined_under?(job, root) }.map(&:name).sort
  end

  def defined_under?(job, root) = Object.const_source_location(job.name)&.first.to_s.start_with?("#{root}/")

  def spec_file(job) = Rails.root.join("spec/jobs/#{job.underscore}_spec.rb")

  def missing_message(job)
    "#{job}: no `it_behaves_like \"a job that is safe to run twice\"` inside `RSpec.describe #{job}` in " \
      "#{spec_file(job).relative_path_from(Rails.root)}. Add it with a setup in which the first run does something, " \
      "or add the job to spec/config/jobs_run_twice.yml with a reason."
  end

  def run_twice_example?(job) = spec_file(job).file? && RunTwiceExampleScan.covered?(spec_file(job).read, job)

  it "finds the jobs through Rails" do
    expect(jobs).to include("ApplicationJob", "CardTapJob", "GoogleCalendar::EventPushJob",
                            "ApplicationMailDeliveryJob")
    expect(jobs.size).to eq(Dir[Rails.root.join("app/jobs/**/*_job.rb")].size)
  end

  it "gives every job the run-twice example in its own spec file, or lists it with a reason" do
    missing = (jobs - listed).reject { |job| run_twice_example?(job) }

    expect(missing).to be_empty, missing.map { |job| missing_message(job) }.join("\n")
  end

  it "lists only jobs that exist and have no example yet" do
    gone = listed - jobs
    done = (listed & jobs).select { |job| run_twice_example?(job) }

    expect(gone).to be_empty, "#{gone.join(', ')}: listed in jobs_run_twice.yml but no such job: delete the entry"
    expect(done).to be_empty, "#{done.join(', ')}: has the example now: delete its entry from jobs_run_twice.yml"
  end

  it "lists each job once, with a reason" do
    expect(listed.tally.select { |_, times| times > 1 }.keys).to be_empty
    expect(allowlist.select { |entry| entry[:reason].to_s.strip.empty? }).to be_empty
  end

  describe "the scan" do
    let(:example) { 'it_behaves_like "a job that is safe to run twice" do; end' }

    def covered?(source) = RunTwiceExampleScan.covered?(source, "CardTapJob")

    it "finds the example inside the job's describe, however deeply grouped" do
      expect(covered?("RSpec.describe CardTapJob, type: :job do\n  #{example}\nend")).to be(true)
      expect(covered?("RSpec.describe CardTapJob do\n  describe 'x' do\n    context 'y' do\n" \
                      "      #{example}\n    end\n  end\nend")).to be(true)
    end

    it "does not take the words elsewhere in the file for the example" do
      text = 'it_behaves_like "a job that is safe to run twice"'
      expect(covered?("RSpec.describe CardTapJob do\n  X = <<~TEXT\n    #{text}\n  TEXT\nend")).to be(false)
      expect(covered?("RSpec.describe CardTapJob do\nend\nRSpec.describe OtherJob do\n  #{example}\nend"))
        .to be(false)
      expect(covered?("RSpec.describe CardTapJob do\n  shared_examples 'unused' do\n    #{example}\n  end\nend"))
        .to be(false)
    end

    it "does not count an example in a skipped group" do
      ["xdescribe 'x' do", "describe 'x', skip: true do", "describe 'x', :skip do", "context 'x', skip: 'later' do",
       "describe 'x' do\n  before { skip }", "describe 'x' do\n  skip 'later'"].each do |group|
        expect(covered?("RSpec.describe CardTapJob do\n  #{group}\n    #{example}\n  end\nend"))
          .to be(false), group
      end
      expect(covered?("RSpec.describe CardTapJob, :skip do\n  #{example}\nend")).to be(false)
      expect(covered?("RSpec.describe CardTapJob do\n  x#{example}\nend")).to be(false)
    end

    it "does not count an example whose own block skips it" do
      with_block = lambda do |line|
        %(RSpec.describe CardTapJob do\n  it_behaves_like "a job that is safe to run twice" do\n    #{line}\n  end\nend)
      end
      expect(covered?(with_block.call("before { travel_to(time) }"))).to be(true)
      expect(covered?(with_block.call("before { skip 'later' }"))).to be(false)
      expect(covered?(with_block.call("skip"))).to be(false)
    end
  end
end
