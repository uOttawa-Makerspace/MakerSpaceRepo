# frozen_string_literal: true

namespace :active_volunteers do
  desc "Check if volunteers are active or not"
  task check_volunteers_status: :environment do
    Program.refresh_volunteer_activity!
  end

  desc "Check if volunteers had at least one task completed"
  task check_volunteers_tasks_performance: :environment do
    Program.refresh_volunteer_task_activity!
  end
end
