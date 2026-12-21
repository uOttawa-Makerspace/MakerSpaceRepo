FactoryBot.define do
  factory :key do
    association :space
    sequence(:number) { |n| n }
    custom_keycode { Faker::Alphanumeric.alphanumeric(number: 10) }

    trait :regular_key_type do
      key_type { :regular }
    end
    trait :sub_master_key_type do
      key_type { :sub_master }
    end
    # A keycard opens no space's lock, so it has no space unless a spec gives it one.
    trait :keycard_key_type do
      key_type { :keycard }
      space { nil }
    end

    trait :unknown_status do
      status { :unknown }
    end
    trait :inventory_status do
      status { :inventory }
    end
    trait :held_status do
      status { :held }
    end
    trait :lost_status do
      status { :lost }
    end
  end
end
