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

  # Runs a command whose output goes to a pipe, and starts the time limit only once the command has printed a line:
  # run calls Process.detach between the spawn and the limit. A command that dies first closes the pipe, so nothing
  # waits for a line that will not come. Returns the process, that line and what was printed after it.
  def run_once_ready(script, **options)
    IO.pipe do |reader, writer|
      ready = nil
      allow(Process).to receive(:detach).and_wrap_original do |detach, pid|
        writer.close
        ready = reader.gets
        detach.call(pid)
      end
      process = described_class.new(command(script), log: writer, limit: 0, **options).run
      [ process, ready, reader.read ]
    end
  end

  it "returns the status and the output of a command that ends by itself" do
    process = run("puts 'done'; $stderr.write('and said'); exit 3")

    expect(process.status.exitstatus).to eq(3)
    expect(process.stopped?).to be(false)
    expect(File.read(log.path)).to include("done", "and said")
  end

  it "interrupts a command at the limit" do
    process = run("sleep 60", limit: 0)

    expect(process).to be_stopped
    expect(process.status).not_to be_success
  end

  it "kills a command that does not stop when interrupted, with what it started" do
    started = "trap(:INT, 'IGNORE'); child = Process.spawn('sleep 60 && echo survived'); "
    noted = "File.write(#{pids.path.dump}, child.to_s + ' ', mode: 'a'); puts 'ready'; STDOUT.flush; sleep 60"

    process, ready, rest = run_once_ready(started + noted, grace: 0)

    expect(process).to be_stopped
    expect(process.status.termsig).to eq(Signal.list.fetch("KILL"))
    # the rest is read only once every process holding the pipe is gone, and a survivor would have said so
    expect([ ready, rest ]).to eq([ "ready\n", "" ])
  end

  it "gives an interrupted command the time to end by itself, so that mutant can write what it has" do
    process, ready, = run_once_ready("trap(:INT) { sleep 2; exit 5 }; puts 'ready'; STDOUT.flush; sleep 60")

    expect(ready).to eq("ready\n")
    expect(process).to be_stopped
    expect(process.status.exitstatus).to eq(5)
  end

  it "kills what a command that ended by itself left running in its group" do
    reader, writer = IO.pipe
    started = "child = Process.spawn('sleep 60 && echo survived'); "
    noted = "File.write(#{pids.path.dump}, child.to_s + ' ', mode: 'a'); puts 'started'"
    described_class.new(command(started + noted), log: writer, limit: 60).run
    writer.close

    # as above: the read ends only once nothing that holds the pipe is left
    expect(reader.read).to eq("started\n")
    reader.close
  end

  it "says that a command cannot be started" do
    missing = [ "/no/such/command" ]

    expect { described_class.new(missing, log: log.path, limit: 60).run }.to raise_error(Errno::ENOENT)
  end
end
