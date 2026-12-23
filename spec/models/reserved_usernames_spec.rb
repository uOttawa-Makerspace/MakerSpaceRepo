# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Reserved usernames", mutant_expression: "ReservedUsernames*" do
  def first_segments
    Rails.application.routes.routes.filter_map do |route|
      segment = route.path.spec.to_s.delete_prefix("/").split("/").first.to_s.sub(/\(.*/, "")
      segment unless segment.empty? || segment.start_with?(":", "*")
    end.uniq
  end

  it "covers the first static segment of every route" do
    missing = first_segments.reject { |segment| ReservedUsernames.include?(segment) }
    expect(missing).to be_empty
    expect(ReservedUsernames.all).to include("admin", "search", "faq", "help", "login", "staff", "settings")
  end

  describe "the list read from the routes" do
    let(:routes) do
      ActionDispatch::Routing::RouteSet.new.tap do |set|
        set.draw do
          root to: "pages#home"
          get "/Upper", to: "pages#home"
          get "/admin/users", to: "pages#home"
          get "/admin/spaces", to: "pages#home"
          get "/faq(/:topic)", to: "pages#home"
          get "/:username", to: "pages#home"
          get "*path", to: "pages#home"
        end
      end
    end

    before do
      allow(Rails.application).to receive(:routes).and_return(routes)
      ReservedUsernames.reset!
    end

    after { ReservedUsernames.reset! }

    it "holds each first static segment once, in lower case, and nothing dynamic" do
      expect(ReservedUsernames.first_segments).to eq(%w[upper admin faq])
      expect(ReservedUsernames.all).to eq(Set["upper", "admin", "faq"])
      expect(ReservedUsernames.all).to be_frozen
    end

    it "answers for any case, and no for a free name or no name" do
      expect(%w[upper UPPER Faq].map { |name| ReservedUsernames.include?(name) }).to eq([true, true, true])
      expect(ReservedUsernames.include?(:admin)).to be(true)
      expect(ReservedUsernames.include?("nobody")).to be(false)
      expect(ReservedUsernames.include?(nil)).to be(false)
    end

    it "keeps the list it read until it is reset" do
      expect(ReservedUsernames.include?("later")).to be(false)
      routes.clear!
      routes.draw { get "/later", to: "pages#home" }
      expect(ReservedUsernames.include?("later")).to be(false)
      ReservedUsernames.reset!
      expect(ReservedUsernames.include?("later")).to be(true)
    end
  end

  describe "User validation", mutant_expression: "User#username_not_reserved" do
    it "rejects a new user named like a route, whatever the case" do
      %w[admin Search FAQ staff Settings].each do |name|
        user = build(:user, :regular_user, username: name)
        expect(user).not_to be_valid
        expect(user.errors[:username]).to eq(["is reserved"])
      end
    end

    it "rejects changing an existing user to a reserved name" do
      user = create(:user, :regular_user)
      expect(user.update(username: "Help")).to be(false)
      expect(user.errors[:username]).to eq(["is reserved"])
      expect(user.reload.username).not_to eq("Help")
    end

    it "accepts an unrelated name and leaves existing users alone" do
      expect(build(:user, :regular_user, username: "jessjourney")).to be_valid
      user = create(:user, :regular_user)
      user.update_columns(username: "explore")
      expect(user.reload.update(name: "Renamed")).to be(true)
      expect(user.reload.name).to eq("Renamed")
      expect(user.username).to eq("explore")
    end
  end

  # The app is only an identity provider (SAML): accounts are never created from
  # an assertion, so no username is derived there.
end
