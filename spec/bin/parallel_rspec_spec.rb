require "rails_helper"
require "open3"

# Runs bin/parallel_rspec with a stand-in `bundle` on PATH that records each call,
# so the spec sees the parallel_rspec command line without running any specs.
RSpec.describe "bin/parallel_rspec" do
  let(:script) { Rails.root.join("bin/parallel_rspec").to_s }

  def run_script(*args, env: {})
    Dir.mktmpdir do |dir|
      log = File.join(dir, "calls.log")
      fake = File.join(dir, "bundle")
      File.write(fake, <<~SH)
        #!/bin/sh
        if [ "$2" = "ruby" ]; then echo spec/models/a_spec.rb; fi
        echo "$*" >> "#{log}"
      SH
      File.chmod(0o755, fake)
      clean = { "COVERAGE" => nil, "SEED" => nil, "SETUP" => nil, "SPEC_SHARD" => nil }
      full_env = clean.merge("PATH" => "#{dir}:#{ENV.fetch("PATH")}").merge(env)
      _out, err, status = Open3.capture3(full_env, script, *args)
      calls = File.exist?(log) ? File.readlines(log, chomp: true) : []
      [calls.grep(/\Aexec parallel_rspec/), err, status]
    end
  end

  it "runs the whole spec directory when no paths are given" do
    calls, _err, status = run_script("-n", "4")

    expect(status).to be_success
    expect(calls).to eq(["exec parallel_rspec -n 4 spec"])
  end

  it "runs only the given paths" do
    calls, _err, status = run_script("-n", "4", "spec/models", "spec/jobs/a_spec.rb")

    expect(status).to be_success
    expect(calls).to eq(["exec parallel_rspec -n 4 spec/models spec/jobs/a_spec.rb"])
  end

  it "does not take an option's value for a path" do
    calls, _err, status = run_script("--exclude-pattern", "spec/system", "-o", "--fail-fast")

    expect(status).to be_success
    expect(calls).to eq(["exec parallel_rspec --exclude-pattern spec/system -o --fail-fast spec"])
  end

  it "passes the seed with the given paths" do
    calls, _err, status = run_script("spec/models", env: { "SEED" => "1234" })

    expect(status).to be_success
    expect(calls).to eq(["exec parallel_rspec --test-options --order rand:1234 spec/models"])
  end

  it "runs the shard's files when SPEC_SHARD is set without paths" do
    calls, _err, status = run_script(env: { "SPEC_SHARD" => "1/3" })

    expect(status).to be_success
    expect(calls).to eq(["exec parallel_rspec spec/models/a_spec.rb"])
  end

  it "refuses spec paths combined with SPEC_SHARD" do
    calls, err, status = run_script("spec/models", env: { "SPEC_SHARD" => "1/3" })

    expect(status.exitstatus).to eq(2)
    expect(err).to include("SPEC_SHARD cannot be combined with spec paths")
    expect(calls).to be_empty
  end
end
