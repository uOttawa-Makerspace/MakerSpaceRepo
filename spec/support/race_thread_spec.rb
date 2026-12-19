# frozen_string_literal: true

require "rails_helper"

RSpec.describe RaceThread do
  self.use_transactional_tests = false

  # A concurrency example that fails while one of its threads is still working must not have that thread
  # write after the example's cleanup has run: the row would stay in the database for every later example.
  it "waits for a thread still writing when the example body fails, before the group's after hooks run" do
    name = "racethread#{SecureRandom.hex(4)}"
    seen_by_cleanup = nil
    group = RSpec.describe("example that fails with a thread still writing") do
      self.use_transactional_tests = false

      after do
        seen_by_cleanup = Space.where(name: name).exists?
        Space.where(name: name).delete_all
      end

      it("raises while its thread is parked before the write") do
        parked = Queue.new
        in_thread do
          parked << true
          Queue.new.pop(timeout: 0.2)
          Space.create!(name: name, keycode: "key#{name}")
        end
        ThreadPause.await(parked)
        raise "body failed"
      end
    end
    RSpec.world.example_groups.delete(group) # run it here, not again as part of the suite

    group.run(RSpec::Core::NullReporter)

    expect(group.examples.first.exception.message).to eq("body failed")
    expect(seen_by_cleanup).to be(true)
  end

  it "fails the wait for a signal at once when every thread of the example has finished without giving it" do
    signal = Queue.new
    in_thread { :done }.join

    # not "did not signal within 10s": it gives up without waiting out the bound
    expect { ThreadPause.await(signal, "the worker") }
      .to raise_error("the worker did not signal: every thread of the example has finished")
  end

  it "still takes a signal given just before the thread finished" do
    signal = Queue.new
    in_thread { signal << :parked }.join

    expect(ThreadPause.await(signal)).to eq(:parked)
  end

  it "releases a parked thread when the example body fails before releasing it, so the cleanup does not wait" do
    name = "racethread#{SecureRandom.hex(4)}"
    seen_by_cleanup = nil
    group = RSpec.describe("example that fails with a thread parked") do
      self.use_transactional_tests = false

      after do
        seen_by_cleanup = Space.where(name: name).exists?
        Space.where(name: name).delete_all
      end

      it("raises while its thread is parked before the write") do
        parked = Queue.new
        resume = Queue.new
        in_thread do
          parked << true
          ThreadPause.park(resume)
          Space.create!(name: name, keycode: "key#{name}")
        end
        ThreadPause.await(parked)
        raise "body failed"
      end
    end
    RSpec.world.example_groups.delete(group) # run it here, not again as part of the suite
    # A park that ran out by itself would come too late: the settle would kill the thread first.
    stub_const("ThreadPause::PARKED_TIMEOUT", 60)
    stub_const("ThreadPause::LOCK_TIMEOUT", 2)

    group.run(RSpec::Core::NullReporter)

    expect(group.examples.first.exception.message).to eq("body failed")
    expect(seen_by_cleanup).to be(true)
  end

  it "has nothing to wait for in an example that started no thread" do
    expect { settle_race_threads }.not_to raise_error
  end

  it "kills a thread that outlives the wait, so its uncommitted row never appears, and fails loudly" do
    name = "racethread#{SecureRandom.hex(4)}"
    parked = Queue.new
    holder = in_thread do
      Space.transaction do
        Space.create!(name: name, keycode: "key#{name}")
        parked << true
        Queue.new.pop(timeout: ThreadPause::PARKED_TIMEOUT)
      end
    end
    ThreadPause.await(parked)

    expect { settle_race_threads(0.05) }.to raise_error(/race thread still running after 0\.05 s \(.*race_thread_spec\.rb:\d+\)/)

    expect(holder).not_to be_alive
    expect(Space.where(name: name)).not_to exist
  end
end
