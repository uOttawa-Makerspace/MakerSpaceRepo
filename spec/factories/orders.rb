# spec/factories/orders.rb
# frozen_string_literal: true

FactoryBot.define do
  # The status is in_progress unless a trait says otherwise; order_status_id follows it (Order#status=).
  factory :order do
    subtotal { 50.000 }
    total { 50.000 }

    trait :completed do
      status { :completed }
    end

    trait :with_item do
      after(:create) { |order| create(:order_item, order: order) }
    end
  end
end
