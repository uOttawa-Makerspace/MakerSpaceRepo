FactoryBot.define do
  factory :staff_external_unavailability do
    association :user, :staff
    ics_url { "https://calendar.example.com/staff.ics" }
  end
end
