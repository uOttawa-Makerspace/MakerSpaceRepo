# frozen_string_literal: true

require "rails_helper"

# The six endpoints that fill a "choose a user" picker: what they match, whom they let search which
# fields, how many rows they return, and the keys of each row. They do not return email addresses.
RSpec.describe "User pickers", type: :request do
  include SpacesSpecHelpers

  # How each endpoint is asked, who may ask, who is offered, and the keys of a row per asking role.
  # `rule` holds what the match rule decides: the most rows returned, whether a two character term
  # finds anyone, whether a near-miss spelling does, whether staff find users by username, and
  # whether accents are ignored.
  PICKERS = {
    users_search: {
      askers: %i[regular staff], candidate: :regular_user,
      keys: { regular: %w[username], staff: %w[name username] },
      rule: { limit: { regular: 10, staff: 30 }, short: { regular: false, staff: true }, typo: true, staff_username: true, accents: true }
    },
    staff_populate: {
      askers: %i[staff], candidate: :regular_user, keys: { staff: %w[name username] },
      rule: { limit: { staff: 30 }, short: true, typo: true, staff_username: true, accents: true }
    },
    booking_users: {
      askers: %i[staff], candidate: :regular_user, keys: { staff: %w[id name] },
      rule: { limit: { staff: 30 }, short: false, typo: false, staff_username: true, accents: true }
    },
    kit_users: {
      askers: %i[admin], candidate: :regular_user, keys: { admin: %w[id name username] },
      rule: { limit: { admin: 30 }, short: false, typo: false, staff_username: true, accents: true }
    },
    volunteer_users: {
      askers: %i[staff], candidate: :volunteer_with_volunteer_program, keys: { staff: %w[id name username] },
      rule: { limit: { staff: 30 }, short: false, typo: false, staff_username: true, accents: true }
    },
    repo_users: {
      askers: %i[regular staff], candidate: :regular_user,
      keys: { regular: %w[id username], staff: %w[id name username] },
      rule: { limit: { regular: 10, staff: 10 }, short: true, typo: false, staff_username: false, accents: false, trim: false }
    }
  }.freeze

  ROLE_TRAITS = { regular: :regular_user, staff: :staff, admin: :admin }.freeze

  def ask(picker, term)
    case picker
    when :users_search then get search_users_path, params: { search: term }, as: :json
    when :staff_populate then get staff_dashboard_populate_users_path(format: :json), params: { search: term }
    when :booking_users then get users_sub_space_booking_index_path, params: { query: term }
    when :kit_users then get populate_kit_users_project_kits_path, params: { search: term }
    when :volunteer_users then get populate_users_volunteers_path, params: { search: term }
    when :repo_users then get "/repositories/populate_users", params: { search: term }
    end
    expect(response).to have_http_status(:ok)
    rows = JSON.parse(response.body)
    rows.is_a?(Hash) ? rows.fetch("users") : rows
  end

  def sign_in_asker(role)
    log_in!(create(:user, ROLE_TRAITS.fetch(role), booking_approval: true))
  end

  def candidate(picker, **attrs)
    create(:user, PICKERS.dig(picker, :candidate), **attrs)
  end

  PICKERS.each do |picker, config|
    describe picker do
      rule = config[:rule]

      config[:askers].each do |role|
        context "asked by #{role}" do
          short = rule[:short].is_a?(Hash) ? rule[:short][role] : rule[:short]

          before { sign_in_asker(role) }

          it "returns each match as exactly #{config[:keys][role].join(", ")}, never an email" do
            candidate(picker, name: "Quillon Pinned", username: "quillonp", email: "pickerpin@example.com")
            rows = ask(picker, "quillon")
            expect(rows.size).to eq(1)
            expect(rows.first.keys).to match_array(config[:keys][role])
            expect(response.body).not_to include("pickerpin")
          end

          it "returns at most #{rule[:limit][role]} rows" do
            (rule[:limit][role] + 5).times { |n| candidate(picker, name: "Quillon Crowd", username: "crowd#{n}") }
            expect(ask(picker, "crowd").size).to eq(rule[:limit][role])
          end

          it "never offers deleted users" do
            candidate(picker, name: "Quillon Gone", username: "quillongone", deleted: true)
            expect(ask(picker, "quillongone")).to eq([])
          end

          it "treats % and _ as plain characters" do
            candidate(picker, name: "Quillon Pinned", username: "quillonp")
            expect(ask(picker, "%%%")).to eq([])
            expect(ask(picker, "quil_on")).to eq([]) unless rule[:typo]
          end

          it "ignores case and surrounding spaces" do
            candidate(picker, name: "Quillon Pinned", username: "quillonp")
            expect(ask(picker, "  QUILLON ").size).to eq(rule[:trim] == false ? 0 : 1)
          end

          it "answers a two character term #{short ? "with matches" : "with nothing"}" do
            candidate(picker, name: "Qu Pinned", username: "qupinned")
            expect(ask(picker, "qu").any?).to eq(short)
          end

          it "answers a blank or missing term with nothing or without error" do
            candidate(picker, name: "Quillon Pinned", username: "quillonp")
            expect(ask(picker, "")).to be_a(Array)
          end
        end
      end

      context "asked by staff" do
        before { sign_in_asker(config[:askers].include?(:staff) ? :staff : :admin) }

        it "#{rule[:staff_username] ? "finds" : "does not find"} a user by username alone" do
          candidate(picker, name: "Plain Person", username: "zorbaxel")
          expect(ask(picker, "zorbaxel").any?).to eq(rule[:staff_username])
        end

        it "#{rule[:typo] ? "finds" : "does not find"} a user by a misspelled name" do
          candidate(picker, name: "Zebulon Quasar", username: "zquasar")
          expect(ask(picker, "Zebulan Quaser").any?).to eq(rule[:typo])
        end

        it "#{rule[:accents] ? "ignores" : "respects"} accents" do
          candidate(picker, name: "José Zéphyr", username: "jzephyr")
          expect(ask(picker, "jose zeph").any?).to eq(rule[:accents])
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
