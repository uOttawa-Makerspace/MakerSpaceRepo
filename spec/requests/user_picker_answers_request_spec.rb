# frozen_string_literal: true

require "rails_helper"

# What each picker endpoint answers, exactly: the body for staff and for other signed-in users, the
# order and limit, the minimum term length, and who is refused. The shared matching rules (accents,
# wildcards, case) are in user_pickers_request_spec.rb.
RSpec.describe "User picker answers", type: :request,
                                      mutant_expression: [
                                        "UsersController#search", "StaffDashboardController#populate_users",
                                        "RepositoriesController#populate_users", "SubSpaceBookingController#users",
                                        "ProjectKitsController#populate_kit_users", "VolunteersController#populate_users",
                                        "User.picker_search", "AnswersUserPicker*"
                                      ] do
  include SpacesSpecHelpers

  # path: how it is asked; wrapped: whether the rows sit under "users"; keys: the keys of a row per
  # role that may ask; refused: what every other role gets.
  pickers = {
    users_search: {
      ask: ->(term) { get search_users_path, params: { search: term }, as: :json },
      wrapped: true, candidate: :regular_user,
      keys: { regular: %w[username], staff: %w[name username], admin: %w[name username] },
      refused: { anonymous: :unauthorized }
    },
    staff_populate: {
      ask: ->(term) { get staff_dashboard_populate_users_path(format: :json), params: { search: term } },
      wrapped: true, candidate: :regular_user,
      keys: { staff: %w[name username], admin: %w[name username] },
      refused: { anonymous: :redirect, regular: :forbidden }
    },
    booking_users: {
      ask: ->(term) { get users_sub_space_booking_index_path, params: { query: term } },
      wrapped: false, candidate: :regular_user,
      keys: { staff: %w[id name], admin: %w[id name] },
      refused: { anonymous: :redirect, regular: :redirect }
    },
    kit_users: {
      ask: ->(term) { get populate_kit_users_project_kits_path, params: { search: term } },
      wrapped: true, candidate: :regular_user,
      keys: { admin: %w[id name username] },
      refused: { anonymous: :redirect, regular: :redirect, staff: :redirect }
    },
    volunteer_users: {
      ask: ->(term) { get populate_users_volunteers_path, params: { search: term } },
      wrapped: true, candidate: :volunteer_with_volunteer_program,
      keys: { staff: %w[id name username], admin: %w[id name username] },
      refused: { anonymous: :redirect, regular: :redirect }
    },
    repo_users: {
      ask: ->(term) { get "/repositories/populate_users", params: { search: term } },
      wrapped: true, candidate: :regular_user,
      keys: { regular: %w[id username], staff: %w[id name username], admin: %w[id name username] },
      refused: { anonymous: :redirect }
    }
  }

  role_traits = { regular: :regular_user, staff: :staff, admin: :admin }

  # The same request without the term parameter at all.
  without_term = {
    users_search: -> { get search_users_path, as: :json },
    staff_populate: -> { get staff_dashboard_populate_users_path(format: :json) },
    booking_users: -> { get users_sub_space_booking_index_path },
    kit_users: -> { get populate_kit_users_project_kits_path },
    volunteer_users: -> { get populate_users_volunteers_path },
    repo_users: -> { get "/repositories/populate_users" }
  }

  define_method(:rows_of) do |picker, term|
    instance_exec(term, &pickers.fetch(picker)[:ask])
    expect(response).to have_http_status(:ok)
    body = JSON.parse(response.body)
    pickers.fetch(picker)[:wrapped] ? body.fetch("users") : body
  end

  define_method(:make_candidate) do |picker, **attrs|
    create(:user, pickers.dig(picker, :candidate), **attrs)
  end

  define_method(:sign_in_role) do |role|
    log_in!(create(:user, role_traits.fetch(role), booking_approval: true, name: "Asker #{role}", username: "asker#{role}"))
  end

  pickers.each do |picker, config|
    describe picker do
      config[:keys].each do |role, keys|
        context "asked by #{role}" do
          before { sign_in_role(role) }

          it "answers the exact JSON of the match: #{keys.join(", ")}" do
            user = make_candidate(picker, name: "Quillon Pinned", username: "quillonp", email: "pinned@example.com")
            row = { "id" => user.id, "name" => "Quillon Pinned", "username" => "quillonp" }.slice(*keys)
            expected = config[:wrapped] ? { users: [row] } : [row]
            pickers.fetch(picker)[:ask].then { |ask| instance_exec("quillon", &ask) }
            expect(response).to have_http_status(:ok)
            expect(response.body).to eq(expected.to_json)
            expect(response.body).not_to include("pinned@example.com")
          end

          it "orders by name, then id, and stops at ten" do
            ids = Array.new(12) { |n| make_candidate(picker, name: "Order #{n < 6 ? 'B' : 'A'}", username: "ordertest#{n}").id }
            rows = rows_of(picker, "ordertest")
            expect(rows.size).to eq(10)
            expected = ids.each_with_index.sort_by { |id, n| [n < 6 ? "Order B" : "Order A", id] }.first(10)
            # Staff match on username too, so the order is by name for everyone who may ask.
            stored = User.where(id: rows.pluck("id")).pluck(:id, :username).to_h
            usernames = rows.map { |row| row["username"] || stored.fetch(row["id"]) }
            expect(usernames).to eq(expected.map { |_, n| "ordertest#{n}" })
          end

          it "answers a one character term with nothing" do
            make_candidate(picker, name: "Quillon Pinned", username: "quillonp")
            expect(rows_of(picker, "q")).to eq([])
            expect(rows_of(picker, " q ")).to eq([])
          end

          it "answers a request without the term parameter with nothing" do
            make_candidate(picker, name: "Quillon Pinned", username: "quillonp")
            instance_exec(&without_term.fetch(picker))
            expect(response).to have_http_status(:ok)
            expect(JSON.parse(response.body)).to eq(config[:wrapped] ? { "users" => [] } : [])
          end

          it "answers a missing term with nothing" do
            make_candidate(picker, name: "Quillon Pinned", username: "quillonp")
            instance_exec(nil, &config[:ask])
            expect(response).to have_http_status(:ok)
            expect(JSON.parse(response.body)).to eq(config[:wrapped] ? { "users" => [] } : [])
          end
        end
      end

      config[:refused].each do |role, kind|
        it "refuses #{role}" do
          sign_in_role(role) unless role == :anonymous
          make_candidate(picker, name: "Quillon Pinned", username: "quillonp")
          instance_exec("quillon", &config[:ask])
          expect(response.body).not_to include("quillonp")
          kind == :redirect ? expect(response).to(have_http_status(:found)) : expect(response).to(have_http_status(kind))
        end
      end
    end
  end

  it "offers only volunteers on the volunteer picker" do
    sign_in_role(:staff)
    create(:user, :regular_user, name: "Quillon Plain", username: "quillonplain")
    expect(rows_of(:volunteer_users, "quillon")).to eq([])
  end
end
