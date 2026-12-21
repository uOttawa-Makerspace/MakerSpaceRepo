FactoryBot.define do
  factory :quick_access_link do
    association :user
    path { "/" }
    name { "Makerepo" }

    trait :root do
      path { '/' }
      name { 'Makerepo' }
    end

    trait :invalid do
      path { 'admin/invalid' }
      name { 'invalid path' }
    end
  end
end
