# frozen_string_literal: true

require "rails_helper"

# The admin users list and search pages are paged 20 a page. A page that is missing or not a number
# shows the first page; only an admin may open them.
RSpec.describe "Admin users paging", type: :request do
  let(:password) { "asa32A353#" }
  let!(:admin) { create(:user, :admin) }

  before do
    block_external_http!
    # 25 matching users created after the admin: the list shows them newest first, the admin on page 2.
    25.times { |i| create(:user, :regular_user, username: format("pagetest%02d", i), name: format("Pagetest %02d", i)) }
  end

  def sign_in(user)
    post login_authentication_path, params: { username_email: user.username, password: password }
  end

  def doc = Nokogiri::HTML(response.body)

  def listed = response.body.scan(/>pagetest\d\d</).size

  {
    "list" => [->(page) { admin_users_path(page ? { page: page } : {}) }, 5],
    "search" => [->(page) { search_admin_users_path({ q: "pagetest" }.merge(page ? { page: page } : {})) }, 5]
  }.each do |name, (path, last_page_size)|
    describe "the #{name} page" do
      before { sign_in(admin) }

      it "shows the first 20 users for page 1" do
        get instance_exec("1", &path)
        expect(response).to have_http_status(:ok)
        expect(listed).to eq(20)
      end

      it "shows the remaining users for page 2" do
        get instance_exec("2", &path)
        expect(response).to have_http_status(:ok)
        expect(listed).to eq(last_page_size)
      end

      it "shows the first page when no page is given" do
        get instance_exec(nil, &path)
        expect(response).to have_http_status(:ok)
        expect(listed).to eq(20)
      end

      it "shows the first page when the page is not a number" do
        get instance_exec("abc", &path)
        expect(response).to have_http_status(:ok)
        expect(listed).to eq(20)
      end
    end
  end

  describe "page links" do
    before { sign_in(admin) }

    def page_two_hrefs = doc.css("ul.pagination a.page-link").map { |a| a["href"].to_s }.grep(/page=2/)

    it "lead to page 2 of the list and keep its sort" do
      get admin_users_path(sort: "username", direction: "asc")
      expect(page_two_hrefs).not_to be_empty
      expect(page_two_hrefs).to all(include("sort=username", "direction=asc"))
    end

    it "lead to page 2 of the search and keep the query and filter" do
      get search_admin_users_path(q: "pagetest", filter: "Username")
      expect(page_two_hrefs).not_to be_empty
      expect(page_two_hrefs).to all(include("q=pagetest", "filter=Username"))
    end
  end

  describe "who may open them" do
    [
      ["a guest", nil, :redirect_to_login],
      ["a regular user", :regular_user, :redirect_to_root],
      ["a staff member", :staff, :redirect_to_root]
    ].each do |label, trait, _|
      [-> { admin_users_path }, -> { search_admin_users_path(q: "pagetest") }].each do |path|
        it "refuses #{label}" do
          sign_in(create(:user, trait)) if trait
          get instance_exec(&path)
          expect(response).to have_http_status(:found)
          expect(response.body).not_to include("pagetest00")
        end
      end
    end

    it "admits an admin" do
      sign_in(admin)
      get admin_users_path
      expect(response).to have_http_status(:ok)
    end
  end
end
