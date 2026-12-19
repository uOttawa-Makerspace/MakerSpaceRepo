# frozen_string_literal: true

require "rails_helper"

# The new make form as the browser receives it: where it submits and with which
# HTTP method. The create action itself is covered in makes_request_spec.rb.
RSpec.describe "New make form submission", type: :request do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let(:maker) { create(:user, :regular_user) }
  let!(:original) { create(:repository, owner: owner, title: "Original Thing", users: [owner]) }
  let(:create_path) { makes_create_path(owner.username, original.id) }

  before { content_login!(maker) }

  # The form is built on an unsaved make, so it posts with POST and carries no _method override, which
  # is the only method the create route accepts.
  it "posts the form with POST and no method override" do
    get makes_new_path(owner.username, original.id)
    form = Nokogiri::HTML(response.body).at_css("form[action='#{create_path}']")
    expect(form).to be_present
    expect(form["method"]).to eq("post")
    expect(form.at_css("input[name=_method]")).to be_nil
  end

  it "routes the method the form sends to create" do
    expect(Rails.application.routes.recognize_path(create_path, method: :post))
      .to include(controller: "makes", action: "create")
    expect { Rails.application.routes.recognize_path(create_path, method: :patch) }.to raise_error(ActionController::RoutingError)
  end
end
