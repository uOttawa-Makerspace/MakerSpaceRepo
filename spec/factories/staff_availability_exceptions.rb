FactoryBot.define do
  factory :staff_availability_exception do
    association :staff_availability
    start_at { Time.current }
  end
end
