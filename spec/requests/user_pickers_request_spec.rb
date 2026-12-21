# frozen_string_literal: true

require "rails_helper"

# The six endpoints that fill a "choose a user" picker: what they match, whom they let search which
# fields, how many rows they return, and the keys of each row. They do not return email addresses.
RSpec.describe "User pickers", type: :request do
  include SpacesSpecHelpers

  # Every picker follows one rule: at most 10 rows (limit), a two character term already searches, a
  # near-miss spelling finds nobody, staff find users by name or username, accents are ignored and
  # surrounding spaces are trimmed.
  limit = 10

  # How each endpoint is asked, who may ask, who is offered, and the keys of a row per asking role.
  pickers = {
    users_search: {
      request: ->(term) { get search_users_path, params: { search: term }, as: :json },
      askers: %i[regular staff], candidate: :regular_user,
      keys: { regular: %w[username], staff: %w[name username] }
    },
    staff_populate: {
      request: ->(term) { get staff_dashboard_populate_users_path(format: :json), params: { search: term } },
      askers: %i[staff], candidate: :regular_user, keys: { staff: %w[name username] }
    },
    booking_users: {
      request: ->(term) { get users_sub_space_booking_index_path, params: { query: term } },
      askers: %i[staff], candidate: :regular_user, keys: { staff: %w[id name] }
    },
    kit_users: {
      request: ->(term) { get populate_kit_users_project_kits_path, params: { search: term } },
      askers: %i[admin], candidate: :regular_user, keys: { admin: %w[id name username] }
    },
    volunteer_users: {
      request: ->(term) { get populate_users_volunteers_path, params: { search: term } },
      askers: %i[staff], candidate: :volunteer_with_volunteer_program, keys: { staff: %w[id name username] }
    },
    repo_users: {
      request: ->(term) { get "/repositories/populate_users", params: { search: term } },
      askers: %i[regular staff], candidate: :regular_user,
      keys: { regular: %w[id username], staff: %w[id name username] }
    }
  }

  role_traits = { regular: :regular_user, staff: :staff, admin: :admin }

  # Asks the endpoint and returns its rows, whether it answers a list or { users: [...] }.
  define_method(:ask) do |picker, term|
    instance_exec(term, &pickers.fetch(picker)[:request])
    expect(response).to have_http_status(:ok)
    rows = JSON.parse(response.body)
    rows.is_a?(Hash) ? rows.fetch("users") : rows
  end

  define_method(:sign_in_asker) do |role|
    log_in!(create(:user, role_traits.fetch(role), booking_approval: true))
  end

  define_method(:candidate) do |picker, **attrs|
    create(:user, pickers.dig(picker, :candidate), **attrs)
  end

  pickers.each do |picker, config|
    describe picker do
      config[:askers].each do |role|
        context "asked by #{role}" do
          before { sign_in_asker(role) }

          it "returns each match as exactly #{config[:keys][role].join(", ")}, never an email" do
            candidate(picker, name: "Quillon Pinned", username: "quillonp", email: "pickerpin@example.com")
            rows = ask(picker, "quillon")
            expect(rows.size).to eq(1)
            expect(rows.first.keys).to match_array(config[:keys][role])
            expect(response.body).not_to include("pickerpin")
          end

          it "returns at most #{limit} rows" do
            (limit + 5).times { |n| candidate(picker, name: "Quillon Crowd", username: "crowd#{n}") }
            expect(ask(picker, "crowd").size).to eq(limit)
          end

          it "never offers deleted users" do
            candidate(picker, name: "Quillon Gone", username: "quillongone", deleted: true)
            expect(ask(picker, "quillongone")).to eq([])
          end

          it "treats % and _ as plain characters" do
            candidate(picker, name: "Quillon Pinned", username: "quillonp")
            expect(ask(picker, "%%%")).to eq([])
            expect(ask(picker, "quil_on")).to eq([])
          end

          it "ignores case and surrounding spaces" do
            candidate(picker, name: "Quillon Pinned", username: "quillonp")
            expect(ask(picker, "  QUILLON ").size).to eq(1)
          end

          it "answers a two character term with matches" do
            candidate(picker, name: "Qu Pinned", username: "qupinned")
            expect(ask(picker, "qu").any?).to eq(true)
          end

          it "answers a blank or missing term with nothing or without error" do
            candidate(picker, name: "Quillon Pinned", username: "quillonp")
            expect(ask(picker, "")).to be_a(Array)
          end
        end
      end

      context "asked by staff" do
        before { sign_in_asker(config[:askers].include?(:staff) ? :staff : :admin) }

        it "finds a user by username alone" do
          candidate(picker, name: "Plain Person", username: "zorbaxel")
          expect(ask(picker, "zorbaxel").any?).to eq(true)
        end

        it "does not find a user by a misspelled name" do
          candidate(picker, name: "Zebulon Quasar", username: "zquasar")
          expect(ask(picker, "Zebulan Quaser").any?).to eq(false)
        end

        it "ignores accents" do
          candidate(picker, name: "José Zéphyr", username: "jzephyr")
          expect(ask(picker, "jose zeph").any?).to eq(true)
        end
      end

      it "gives a regular user a username match only" do
        next unless config[:askers].include?(:regular)

        sign_in_asker(:regular)
        candidate(picker, name: "Findable Person", username: "otherhandle")
        expect(ask(picker, "findable")).to eq([])
        expect(ask(picker, "otherhandle").size).to eq(1)
      end
    end
  end
end
