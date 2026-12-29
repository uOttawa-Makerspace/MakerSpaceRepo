# frozen_string_literal: true

require "rails_helper"

# The explore page, a project proposal's linked repositories and a user's liked repositories share the same
# sort options: newest first by default (also for an unknown or malformed sort), most likes, most makes, or
# most recently updated.
RSpec.describe "Repository sort order",
  type: :request,
  mutant_expression: ["RepositorySorting*", "SearchController*", "ProjectProposalsController*", "UsersController*"] do
  let(:owner) { create(:user, :regular_user) }
  let(:proposal) { create(:project_proposal, :approved, user: owner) }

  around { |example| travel_to(Time.zone.local(2026, 11, 14, 12)) { example.run } }

  let!(:repos) do
    {
      "Oldest Liked" => { like: 9, make: 1, created_at: 3.days.ago, updated_at: 3.days.ago },
      "Middle Made" => { like: 1, make: 9, created_at: 2.days.ago, updated_at: 2.days.ago },
      "Newest Plain" => { like: 0, make: 0, created_at: 1.day.ago, updated_at: 4.days.ago }
    }.map do |title, attrs|
      repo = create(:repository, owner: owner, title: title, share_type: "public", project_proposal_id: proposal.id)
      repo.tap { |r| r.update_columns(attrs) }
    end
  end

  def titles_in_order(body)
    repos.map(&:title).sort_by { |title| body.index(title) || raise("#{title} not listed") }
  end

  EXPECTED = {
    nil => ["Newest Plain", "Middle Made", "Oldest Liked"],
    "newest" => ["Newest Plain", "Middle Made", "Oldest Liked"],
    "most_likes" => ["Oldest Liked", "Middle Made", "Newest Plain"],
    "most_makes" => ["Middle Made", "Oldest Liked", "Newest Plain"],
    "recently_updated" => ["Middle Made", "Oldest Liked", "Newest Plain"],
    "unknown" => ["Newest Plain", "Middle Made", "Oldest Liked"],
    ["most_likes"] => ["Newest Plain", "Middle Made", "Oldest Liked"]
  }.freeze

  {
    "explore page" => ->(params) { get explore_path, params: params },
    "search page without a query" => ->(params) { get search_path, params: params },
    "project proposal page" => ->(params) { get project_proposal_path(proposal), params: params },
    "liked repositories page" => lambda do |params|
      repos.each { |repo| Like.create!(user_id: owner.id, repository_id: repo.id) }
      post login_authentication_path, params: { username_email: owner.username, password: "asa32A353#" }
      get likes_user_path(owner.username), params: params
    end
  }.each do |page, visit|
    describe page do
      EXPECTED.each do |sort, order|

        it "orders by #{sort.inspect}" do
          instance_exec(sort.nil? ? {} : { sort: sort }, &visit)

          expect(response).to have_http_status(:ok)
          expect(titles_in_order(response.body)).to eq(order)
        end
      end
    end
  end

  # With a search text and no sort chosen (or an unknown one) the most relevant come first; a chosen sort orders
  # the results otherwise, and relevance only breaks its ties.
  describe "search page with a query", mutant_expression: "SearchController#search" do
    let!(:repos) do
      {
        "Lamp" => { like: 0, make: 0, created_at: 3.days.ago, updated_at: 4.days.ago },
        "Lamp Stand" => { like: 1, make: 9, created_at: 2.days.ago, updated_at: 2.days.ago },
        "Tall Lamp Stand Kit" => { like: 9, make: 1, created_at: 1.day.ago, updated_at: 3.days.ago }
      }.map do |title, attrs|
        create(:repository, owner: owner, title: title, share_type: "public").tap { |repo| repo.update!(attrs) }
      end
    end

    def card_titles
      Nokogiri::HTML(response.body).css(".card-body .media-card-title").map { |title| title.text.squish }
    end

    {
      nil => ["Lamp", "Lamp Stand", "Tall Lamp Stand Kit"],
      "relevance" => ["Lamp", "Lamp Stand", "Tall Lamp Stand Kit"],
      "newest" => ["Tall Lamp Stand Kit", "Lamp Stand", "Lamp"],
      "most_likes" => ["Tall Lamp Stand Kit", "Lamp Stand", "Lamp"],
      "most_makes" => ["Lamp Stand", "Tall Lamp Stand Kit", "Lamp"],
      "recently_updated" => ["Lamp Stand", "Tall Lamp Stand Kit", "Lamp"],
      "unknown" => ["Lamp", "Lamp Stand", "Tall Lamp Stand Kit"]
    }.each do |sort, order|
      it "orders the matches by #{sort.inspect}" do
        get search_path, params: { q: "Lamp", sort: sort }.compact

        expect(response).to have_http_status(:ok)
        expect(card_titles).to eq(order)
      end
    end

    # What the form of the page last shown sends as the sort when a text is typed and nothing else is touched.
    def ticked_sort
      Nokogiri::HTML(response.body).at_css("#explore-filters input[name=sort][checked]")["value"]
    end

    it "brings the most relevant first for a text typed on the explore page, or on the search page without a text" do
      [explore_path, explore_path(sort: "unknown"), search_path].each do |start|
        get start
        get search_path, params: { q: "Lamp", sort: ticked_sort }

        expect(card_titles).to eq(["Lamp", "Lamp Stand", "Tall Lamp Stand Kit"])
      end
    end

    it "keeps a sort chosen before the next text is typed, also newest and also when the text was cleared" do
      {
        search_path(q: "Kit", sort: "newest") => ["Tall Lamp Stand Kit", "Lamp Stand", "Lamp"],
        search_path(q: "", sort: "newest") => ["Tall Lamp Stand Kit", "Lamp Stand", "Lamp"],
        explore_path(sort: "most_makes") => ["Lamp Stand", "Tall Lamp Stand Kit", "Lamp"]
      }.each do |start, order|
        get start
        get search_path, params: { q: "Lamp", sort: ticked_sort }

        expect(card_titles).to eq(order)
      end
    end

    it "sends newest when it is picked in place of another chosen sort" do
      get search_path, params: { q: "", sort: "most_likes" }

      expect(Nokogiri::HTML(response.body).at_css("#sort_newest")["value"]).to eq("newest")
    end

    it "puts the closest title first among matches the sort ranks equal" do
      repos.each { |repo| repo.update!(like: 5) }

      get search_path, params: { q: "Lamp", sort: "most_likes" }

      expect(card_titles).to eq(["Lamp", "Lamp Stand", "Tall Lamp Stand Kit"])
    end

    it "keeps the other filters and pages by 12" do
      12.times { |n| create(:repository, owner: owner, title: "Lamp Shade #{n}", share_type: "public") }

      get search_path, params: { q: "Lamp", sort: "most_makes", page: 2 }

      expect(card_titles.size).to eq(3)
    end
  end

  # The explore and search pages mark the sort applied: newest when none (or an unknown one) was asked for, and
  # relevance instead when there is a search text. Relevance is offered only with a search text.
  describe "explore page sort control", mutant_expression: ["SearchController#explore", "SearchController#search"] do
    def checked_sorts = sorts("[checked]")

    def offered_sorts = sorts

    # By id: "newest" sends no value while there is no search text.
    def sorts(state = "")
      Nokogiri::HTML(response.body).css("input[name=sort]#{state}").map { |radio| radio["id"].delete_prefix("sort_") }
    end

    {
      nil => %w[newest relevance], "newest" => %w[newest newest], "most_likes" => %w[most_likes most_likes],
      "most_makes" => %w[most_makes most_makes], "recently_updated" => %w[recently_updated recently_updated],
      "relevance" => %w[newest relevance], "unknown" => %w[newest relevance], ["most_likes"] => %w[newest relevance]
    }.each do |sort, (browsing, searching)|
      it "marks #{browsing} without a search text and #{searching} with one for #{sort.inspect}" do
        get explore_path, params: { sort: sort }.compact
        expect(checked_sorts).to eq([browsing])

        get search_path, params: { sort: sort }.compact
        expect(checked_sorts).to eq([browsing])

        get search_path, params: { q: "Liked", sort: sort }.compact
        expect(checked_sorts).to eq([searching])
      end
    end

    it "offers relevance only with a search text" do
      get search_path
      expect(offered_sorts).to eq(%w[newest most_likes most_makes recently_updated])

      get search_path, params: { q: "Lamp" }
      expect(offered_sorts).to eq(%w[relevance newest most_likes most_makes recently_updated])
    end
  end

  describe "liked repositories page sort label", mutant_expression: "UsersController#likes" do
    def sort_label
      Nokogiri::HTML(response.body).at_css("#sort-dropdown-menu").text.squish
    end

    before { post login_authentication_path, params: { username_email: owner.username, password: "asa32A353#" } }

    { "most_likes" => "Most Likes", "unknown" => "Newest", ["most_likes"] => "Newest" }
      .each do |sort, label|
        it "names the sort applied for #{sort.inspect}" do
          get likes_user_path(owner.username), params: { sort: sort }

          expect(response).to have_http_status(:ok)
          expect(sort_label).to eq(label)
        end
      end

    it "names the newest when none is chosen" do
      get likes_user_path(owner.username)

      expect(sort_label).to eq("Newest")
    end
  end
end
