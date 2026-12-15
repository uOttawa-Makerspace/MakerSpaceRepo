FactoryBot.define do
  factory :job_task_quote do
    association :job_task
    price { 10.0 }
    service_price { 5.0 }
    service_quantity { 2.0 }
  end
end
