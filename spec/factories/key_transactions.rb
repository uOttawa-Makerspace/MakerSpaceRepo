FactoryBot.define do
  factory :key_transaction do
    association :user
    association :key
    deposit_amount { 20 }

    trait :returned do
      return_date { Date.current }
    end

    trait :deposit_returned do
      deposit_return_date { Date.current }
    end
  end
end
