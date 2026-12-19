# frozen_string_literal: true

require "rails_helper"

# DataTables' stylesheet is part of the head of the pages whose own script builds
# a data table, and of no other page: the pages with a table built by the
# application script download it with DataTables when the table is shown.
RSpec.describe "Data table styles in the page head", type: :request do
  include ContentSpecHelpers

  # A rule only DataTables' own stylesheet has (the application stylesheet
  # restyles a few DataTables class names for the dark theme, not this one).
  let(:data_table_rule) { "div.dt-scroll-body" }

  def head_stylesheets
    Nokogiri::HTML(response.body).css("head link[rel=stylesheet]").map { |link| link["href"] }
  end

  def head_has_data_table_styles?
    head_stylesheets.any? do |href|
      Rails.public_path.join(href.delete_prefix("/")).read.include?(data_table_rule)
    end
  end

  {
    "home page" => -> { root_path },
    "help" => -> { help_path },
    "contact" => -> { contact_path },
    "login" => -> { login_path },
    "getting started" => -> { getting_started_sua_path }
  }.each do |page_name, path|
    it "leaves them out of the #{page_name}" do
      get instance_exec(&path)

      expect(response).to have_http_status(:ok)
      expect(head_stylesheets).not_to be_empty
      expect(head_has_data_table_styles?).to be(false)
    end
  end

  it "loads them in the head of a page whose own script builds a data table" do
    content_sign_in_as(:regular)
    get proficient_projects_path

    expect(response).to have_http_status(:ok)
    expect(head_has_data_table_styles?).to be(true)
  end
end
