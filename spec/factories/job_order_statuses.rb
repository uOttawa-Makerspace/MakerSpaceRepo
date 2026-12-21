FactoryBot.define do
  factory :job_order_status do
    association :job_status
    association :user
  end
end
