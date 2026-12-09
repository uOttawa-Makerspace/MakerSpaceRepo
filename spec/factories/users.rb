# frozen_string_literal: true

# Plaintext "asa32A353#", stored as a FIXED bcrypt hash at bcrypt's minimum cost.
# (The previous literal was cost 12, so every real login in specs spent ~0.3 s
# inside bcrypt; rails_helper's MIN_COST only affects newly created hashes.)
# The hash is a literal, not generated at load time, on purpose: the nobspw
# validator checks the `password` attribute value, which here IS the hash, for any
# name/username/email word longer than 2 chars. A random hash sometimes contained
# e.g. "tom" and failed "Password is too similar to your email/name". This one was
# picked so that it has no run of 3+ letters, so no such word can ever match.
TEST_USER_PASSWORD_HASH = "$2a$04$745165//11.171653//26.Eq7TK1uF2b9cx7T6H6UQ9uS/Vg3ZH3y"

FactoryBot.define do
  factory :user do
    read_and_accepted_waiver_form { true }
    active { true }
    sequence(:email) { |n| "user#{n}#{SecureRandom.hex(3)}@uottawa.ca" }
    # no apostrophes: HTML escaping (&#39;) breaks `include(user.name)` on rendered pages
    name { Faker::Name.name.delete("'") }
    sequence(:username) { |n| "user#{n}#{SecureRandom.hex(3)}" }
    wallet { 1000 }
    confirmed { true }
    password { TEST_USER_PASSWORD_HASH }
    role { "regular_user" }
    identity { "community_member" }
    gender { "Male" }

    trait :regular_user do
    end

    trait :regular_user_not_confirmed do
      confirmed { false }
    end

    trait :regular_user_with_certifications do
      after(:create) do |user|
        create(:certification, :"3d_printing", user_id: user.id)
        create(:certification, :basic_training, user_id: user.id)
      end
    end

    trait :regular_user_with_avatar do
      after(:build) do |avatar|
        avatar.avatar.attach(
          io:
            File.open(
              Rails.root.join("spec", "support", "assets", "avatar.png")
            ),
          filename: "avatar.png",
          content_type: "image/png"
        )
      end
    end

    trait :regular_user_with_broken_avatar do
      avatar { AvatarTestHelper.stl }
    end

    trait :admin do
      role { "admin" }
    end

    # A staff user created with a space is assigned to it, as the calendar specs need. Staff may work in any space
    # and production has staff with a saved space and no assignment (create(:user, role: "staff", space:) builds
    # one): specs about where staff may work use that shape, see staff_without_space_assignment_request_spec.rb.
    trait :staff do
      role { "staff" }

      after(:create) do |user|
        StaffSpace.find_or_create_by!(user: user, space_id: user.space_id) if user.space_id
      end
    end

    trait :volunteer do
      role { "volunteer" }
    end

    trait :unactive_volunteer do
      role { "volunteer" }
    end

    trait :volunteer_with_volunteer_program do
      role { "volunteer" }

      after(:create) do |volunteer|
        Program.create(user_id: volunteer.id, program_type: Program::VOLUNTEER)
      end
    end

    trait :unactive_volunteer_with_volunteer_program do
      role { "volunteer" }

      after(:create) do |volunteer|
        Program.create(
          user_id: volunteer.id,
          program_type: Program::VOLUNTEER,
          active: false
        )
      end
    end

    trait :volunteer_with_dev_program do
      role { "volunteer" }

      after(:create) do |volunteer|
        Program.create(
          user_id: volunteer.id,
          program_type: Program::DEV_PROGRAM
        )
      end
    end

    trait :student do
      identity { "undergrad" }
      program { "BASc in Software Engineering" }
      faculty { "Engineering" }
      year_of_study { 2020 }
      gender { "Female" }
      sequence(:student_id) { |n| "%09d" % n }
    end

    trait :non_engineering do
      program { "Honours BSocSc Political Science " }
      faculty { "Social Sciences" }
    end

    trait :with_staff_spaces do
      after(:create) do |user|
        2.times { StaffSpace.new(user:, space: create(:space)).save! }
      end
    end

    factory :user_with_announcements do
      transient { announcements_count { 5 } }
      after(:create) do |user, evaluator|
        create_list(:announcement, evaluator.announcements_count, user: user)
      end
    end
  end
end
