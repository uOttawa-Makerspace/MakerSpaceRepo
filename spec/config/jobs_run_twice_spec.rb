# frozen_string_literal: true

require "rails_helper"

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

  def example_call
    /^\s*(?:it_behaves_like|include_examples|it_should_behave_like)\s+["']a job that is safe to run twice["']/
  end

  def spec_file(job) = Rails.root.join("spec/jobs/#{job.underscore}_spec.rb")

  def missing_message(job)
    "#{job}: no `it_behaves_like \"a job that is safe to run twice\"` in " \
      "#{spec_file(job).relative_path_from(Rails.root)}. Add it with a setup in which the first run does something, " \
      "or add the job to spec/config/jobs_run_twice.yml with a reason."
  end

  def run_twice_example?(job) = spec_file(job).file? && spec_file(job).read.match?(example_call)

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
end
