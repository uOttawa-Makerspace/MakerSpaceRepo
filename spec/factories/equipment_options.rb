FactoryBot.define do
  factory :equipment_option do
    sequence(:name) { |n| "Equipment #{n}" }
  end
end
