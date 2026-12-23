# frozen_string_literal: true

require "rails_helper"

# The staff and admin announcement pages name each announcement's author, a deleted account's too, marked as deleted
# (DisplayUser).
RSpec.describe "Authors on the announcement pages",
  type: :request,
  mutant_expression: [
    "AnnouncementsController#index", "Admin::AnnouncementsController#index", "DisplayUser*"
  ] do
  let(:viewer) do
    create(:user, :admin).tap { |user| Program.create!(user: user, program_type: Program::VOLUNTEER) }
  end
  let(:author) { create(:user, :admin, name: "ada author", username: "adaauthor") }
  let!(:announcement) { create(:announcement, :volunteer, user: author, description: "Workshop tonight") }

  before { session_login!(viewer) }

  def author_places(path)
    list = path.split("?").first.end_with?("announcements")
    Nokogiri::HTML(response.body).css(list ? "table.sessions-table td.username" : ".row .col-6:nth-child(2)")
  end

  {
    "staff list" => -> { announcements_path },
    "staff page" => -> { announcement_path(announcement) },
    "admin list" => -> { admin_announcements_path },
    "admin page" => -> { admin_announcement_path(announcement) }
  }.each do |name, page_path|
    describe "the #{name}" do
      let(:path) { instance_exec(&page_path) }

      it "names a live author with a link to the profile" do
        get path

        expect(response).to have_http_status(:ok)
        link = author_places(path).css("a").sole
        expect(link.text).to eq("Ada Author")
        expect(link["href"]).to eq(user_path("adaauthor"))
      end

      { "en" => "Ada Author (deleted account)", "fr" => "Ada Author (compte supprimé)" }.each do |locale, label|
        it "shows '#{label}' without a link once the author's account is deleted (#{locale})" do
          author.update_columns(deleted: true)

          get path, params: { locale: locale }

          expect(response).to have_http_status(:ok)
          place = author_places(path).sole
          expect(place.text).to include(label)
          expect(place.css("a")).to be_empty
          expect(response.body).not_to include(user_path("adaauthor"))
        end
      end
    end
  end

  {
    "staff list" => -> { announcements_path },
    "admin list" => -> { admin_announcements_path }
  }.each do |name, page_path|
    describe "the #{name}'s queries" do
      it_behaves_like "a list page whose queries do not grow with its rows" do
        let(:load_page) { -> { get(instance_exec(&page_path)) } }
        let(:add_rows) do
          ->(count) { count.times { create(:announcement, :volunteer, user: create(:user, :admin)) } }
        end
        let(:rows_shown) { -> { Nokogiri::HTML(response.body).css("table.sessions-table tbody tr").size } }
      end
    end
  end
end
