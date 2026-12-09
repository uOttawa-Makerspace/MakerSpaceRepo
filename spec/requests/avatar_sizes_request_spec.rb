# frozen_string_literal: true

require "rails_helper"

# Avatars are served at the size they are shown, as WebP: a small picture in
# the page header and a profile-sized picture on the profile page, both made
# from the upload, never the upload itself.
RSpec.describe "Avatar sizes", type: :request, mutant_expression: "UsersController*" do
  include ContentSpecHelpers

  let(:viewer) { create(:user, :regular_user_with_avatar) }
  let(:owner) { create(:user, :regular_user_with_avatar) }

  before { content_login!(viewer) }

  def image_src(selector)
    Nokogiri::HTML(response.body).at_css(selector)["src"]
  end

  # The size an Active Storage representation URL asks for.
  def variant_transformations(src)
    expect(src).to include("/rails/active_storage/representations/")
    variation_key = src.split("/")[-2]
    ActiveStorage::Variation.decode(variation_key).transformations
  end

  it "shows the signed-in user's avatar in the header as a WebP picture within 128 pixels" do
    get user_path(owner.username)
    src = image_src("img.avatar")
    expect(variant_transformations(src)).to include(resize_to_limit: [128, 128], format: "webp")

    get src
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("image/webp")
    image = Vips::Image.new_from_buffer(response.body, "")
    expect([image.width, image.height]).to eq([128, 128])
  end

  it "shows the profile owner's avatar at profile size" do
    get user_path(owner.username)
    src = image_src("img.profile-img")
    expect(variant_transformations(src)).to include(resize_to_limit: [880, 880], format: "webp")
    expect(src).to include(owner.avatar.blob.signed_id)
  end

  it "shows the default picture for a user without an avatar" do
    plain = create(:user, :regular_user)
    get user_path(plain.username)
    expect(image_src("img.profile-img")).to eq("/default-avatar.png")
  end
end
