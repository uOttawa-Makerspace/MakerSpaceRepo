# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("lib/mutation_check/timed_process")

# Running mutant under a time limit. Whatever the code under test does, what an example starts does not outlive it:
# every command notes the ids of its processes, which are killed afterwards, and none sleeps longer than a minute,
# for the run that is killed before it gets there (a mutant that hangs).
RSpec.describe MutationCheck::TimedProcess do
  let(:log) { Tempfile.new("timed-process") }
  let(:pids) { Tempfile.new("timed-process-pids") }
  let(:note_pid) { "File.write(#{pids.path.dump}, Process.pid.to_s + ' ', mode: 'a'); " }

  after do
    File.read(pids.path).split.map(&:to_i).each { |pid| kill(pid) }
    pids.close!
    log.close!
  end

  # the process and, when it leads one, its group
  def kill(pid)
    [ -pid, pid ].each do |target|
      Process.kill(:KILL, target)
    rescue Errno::ESRCH
      # already gone
    end
  end

  def command(script)
    [ RbConfig.ruby, "--disable-gems", "-e", note_pid + script ]
  end

  def run(script, limit: 60, grace: 60)
    described_class.new(command(script), log: log.path, limit: limit, grace: grace).run
  end

  it "returns the status and the output of a command that ends by itself" do
    process = run("puts 'done'; $stderr.write('and said'); exit 3")

    expect(process.status.exitstatus).to eq(3)
    expect(process).not_to be_stopped
    expect(File.read(log.path)).to include("done", "and said")
  end

  it "interrupts a command at the limit" do
    process = run("sleep 60", limit: 0)

    expect(process).to be_stopped
    expect(process.status).not_to be_success
  end

  it "kills a command that does not stop when interrupted, with what it started" do
    reader, writer = IO.pipe
    started = "trap(:INT, 'IGNORE'); child = Process.spawn('sleep 60 && echo survived'); "
    noted = "File.write(#{pids.path.dump}, child.to_s + ' ', mode: 'a'); puts 'ready'; STDOUT.flush; sleep 60"
    # the limit is long enough for the trap to be set: the command says so before it is interrupted
    process = described_class.new(command(started + noted), log: writer, limit: 5, grace: 0).run
    writer.close

    expect(process).to be_stopped
    expect(process.status.termsig).to eq(Signal.list.fetch("KILL"))
    # the read ends only once every process holding the pipe is gone, and a survivor would say so
    expect(reader.read).to eq("ready\n")
  end
end
