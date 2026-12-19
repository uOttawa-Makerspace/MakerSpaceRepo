# frozen_string_literal: true

# Runs a rake task with $stdout and $stderr replaced by StringIO objects, for the specs of the tasks under
# spec/tasks. Returns [stdout, stderr, exit_status]; exit_status is nil when the task finished without
# calling `exit`. The original streams are read before anything is swapped, so they are always put back.
module RakeTaskOutput
  def run_rake_task(task, *args)
    out = StringIO.new
    err = StringIO.new
    original = [$stdout, $stderr]
    status = nil
    begin
      $stdout = out
      $stderr = err
      task.invoke(*args)
    rescue SystemExit => e
      status = e.status
    ensure
      $stdout, $stderr = original
    end
    [out.string, err.string, status]
  end
end

RSpec.configure do |config|
  config.include RakeTaskOutput, file_path: %r{spec/tasks/}
end
