# frozen_string_literal: true

require "rails_helper"

# Chunk 16: MakesController. A "make" is a Repository row whose make_id points
# at the original (there is no Make model). This is also where the repository's
# GitHub columns are copied; no GitHub HTTP call is made anywhere in the flow.
#
# Gates: `signed_in`; the original is looked up by id via Repository's default_scope, so soft-deleted
# originals are not found; then its password; then the owner's name in the address.
RSpec.describe "Makes (HTTP contract)", type: :request, mutant_expression: "MakesController*" do
  include ContentSpecHelpers

  let(:owner) { create(:user, :regular_user) }
  let(:maker) { create(:user, :regular_user) }
  let!(:original) do
    create(:repository, owner: owner, title: "Original Thing", users: [owner],
                        license: "Creative Commons - Attribution", github: true,
                        github_url: "https://github.com/x/y")
  end

  def make_params(title: "My Make", description: "built it", image: content_png_upload)
    # The form posts its fields under the "repository" key.
    { repository: { title: title, description: description,
                          photos_attributes: { "0" => { image: image } } } }
  end

  describe "GET new", mutant_expression: "MakesController#new" do
    it "sends a guest to login" do
      get makes_new_path(owner.username, original.id)
      expect(response.location).to include("/login")
    end

    it "renders for a signed-in user" do
      content_login!(maker)
      get makes_new_path(owner.username, original.id)
      expect(response).to have_http_status(:ok)
      # the form is for a new make, so it starts empty instead of carrying the original's text
      expect(Nokogiri::HTML(response.body).at_css("input[name='repository[title]']")["value"]).to be_nil
      # form_for on the repository posts its fields under "repository", and the files as images[]
      expect(response.body).to include('name="repository[title]"')
      expect(response.body).to include('name="repository[description]"')
      expect(response.body).to include('name="images[]"')
    end

    it "answers 404 when the username does not own the id" do
      content_login!(maker)
      get makes_new_path("somebody-else", original.id)
      expect(response).to have_http_status(:not_found)
    end

    it "answers 404 for a soft-deleted original" do
      original.update_columns(deleted: true)
      content_login!(maker)
      get makes_new_path(owner.username, original.id)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "of a project whose owner is gone", mutant_expression: "MakesController#set_repository" do
    let(:ownerless) { Repository::OWNERLESS_ADDRESS_NAME }

    before do
      content_login!(maker)
      owner.update_columns(deleted: true)
    end

    it "shows the form at the project's own address and stores the make" do
      get makes_new_path(ownerless, original.id)
      expect(response).to have_http_status(:ok)

      expect { post makes_create_path(ownerless, original.id), params: make_params }
        .to change(Repository, :count).by(1)
      expect(Repository.unscoped.order(:id).last).to have_attributes(make_id: original.id, user_id: maker.id)
    end

    it "answers 404 under any other name, the gone owner's included" do
      get makes_new_path(owner.username, original.id)
      expect(response).to have_http_status(:not_found)
    end

    it "still asks for the password of a private one, and hides a deleted one" do
      original.update_columns(share_type: "private")
      get makes_new_path(ownerless, original.id)
      expect(response).to redirect_to(password_entry_repository_path(ownerless, original.id))

      original.update_columns(share_type: "public", deleted: true)
      get makes_new_path(ownerless, original.id)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "the owner's name in the address",
    mutant_expression: ["MakesController#set_repository", "SessionsController#require_owner_address"] do
    it "is matched whatever the case, and the project needs no other" do
      content_login!(maker)

      get makes_new_path(owner.username.upcase, original.id)
      expect(response).to have_http_status(:ok)

      get makes_new_path(Repository::OWNERLESS_ADDRESS_NAME, original.id)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST create", mutant_expression: "MakesController#create" do
    it "sends a guest to login and creates nothing" do
      expect { post makes_create_path(owner.username, original.id), params: make_params }
        .not_to change(Repository, :count)
    end

    it "answers 404 and creates nothing when the original is not found" do
      content_login!(maker)
      expect { post makes_create_path("somebody-else", original.id), params: make_params }
        .not_to change(Repository, :count)
      expect(response).to have_http_status(:not_found)
      original.update_columns(deleted: true)
      expect { post makes_create_path(owner.username, original.id), params: make_params }
        .not_to change(Repository, :count)
      expect(response).to have_http_status(:not_found)
    end

    it "creates a public child repository owned by the maker, +15 reputation, original make counter +1" do
      content_login!(maker)
      expect { post makes_create_path(owner.username, original.id), params: make_params }
        .to change(Repository, :count).by(1)
      made = Repository.find_by(title: "My Make")
      expect(made.make_id).to eq(original.id)
      expect(made.parent).to eq(original)
      expect(made.user_id).to eq(maker.id)
      expect(made.share_type).to eq("public")
      expect(made.license).to eq("Creative Commons - Attribution")
      expect(made.github).to eq("t")
      expect(made.github_url).to eq("https://github.com/x/y")
      expect(made.photos.count).to eq(1)
      expect(original.reload.make).to eq(1)
      expect(maker.reload.reputation).to eq(15)
      expect(response).to redirect_to("/#{maker.username}/#{made.slug}")
      expect(original.makes).to eq([made])
    end

    it "adds the maker to the make's members so they can edit and delete it" do
      content_login!(maker)
      post makes_create_path(owner.username, original.id), params: make_params
      # the maker is added to repository.users on create
      made = Repository.find_by(title: "My Make")
      expect(made.users).to eq([maker])
      expect(made.users).not_to include(owner)
      get edit_repository_path(maker.username, made.slug)
      expect(response).to have_http_status(:ok)
      expect { delete repository_path(maker.username, made.slug) }.to change(Repository, :count).by(-1)
    end

    it "deleting a make takes back only the 15 its creation awarded (review)" do
      content_login!(maker)
      post makes_create_path(owner.username, original.id), params: make_params
      made = Repository.find_by(title: "My Make")
      expect(maker.reload.reputation).to eq(15)
      expect { delete repository_path(maker.username, made.slug) }.to change(Repository, :count).by(-1)
      # make_id rows decrement 15, not the 25 a normal repository awards
      expect(maker.reload.reputation).to eq(0)
      expect(owner.reload.reputation).to eq(0)
    end

    it "deleting a normal repository still costs each member 25" do
      maker.update!(reputation: 100)
      mine = create(:repository, owner: maker, title: "Mine", users: [maker])
      content_login!(maker)
      delete repository_path(maker.username, mine.slug)
      expect(maker.reload.reputation).to eq(75)
    end

    it "copies categories and equipment from the original" do
      Category.create!(name: "Laser", repository_id: original.id)
      Equipment.create!(name: "Cutter", repository_id: original.id)
      content_login!(maker)
      post makes_create_path(owner.username, original.id), params: make_params
      made = Repository.find_by(title: "My Make")
      expect(made.categories.pluck(:name)).to eq(["Laser"])
      expect(made.equipments.pluck(:name)).to eq(["Cutter"])
    end

    it "gives the make every category (with its option) and every piece of equipment of the original" do
      option = CategoryOption.create!(name: "Cutting")
      Category.create!(name: "Laser", repository_id: original.id, category_option_id: option.id)
      Category.create!(name: "Wood", repository_id: original.id)
      Equipment.create!(name: "Cutter", repository_id: original.id)
      Equipment.create!(name: "Saw", repository_id: original.id)
      content_login!(maker)
      post makes_create_path(owner.username, original.id), params: make_params
      made = Repository.find_by(title: "My Make")
      expect(made.categories.order(:name).pluck(:name, :category_option_id))
        .to eq([["Laser", option.id], ["Wood", nil]])
      expect(made.equipments.order(:name).pluck(:name)).to eq(%w[Cutter Saw])
      expect(original.categories.count).to eq(2)
      expect(original.equipments.count).to eq(2)
    end

    context "when a step after saving the make is refused" do
      before do
        Category.create!(name: "Laser", repository_id: original.id)
        Equipment.create!(name: "Cutter", repository_id: original.id)
        content_login!(maker)
      end

      def post_make
        post makes_create_path(owner.username, original.id), params: make_params
      end

      def expect_no_copies_stored
        expect(Repository.where(title: "My Make")).to be_empty
        expect(Category.where.not(repository_id: original.id).count).to eq(0)
        expect(Equipment.where.not(repository_id: original.id).count).to eq(0)
        expect(original.categories.pluck(:name)).to eq(["Laser"])
        expect(original.equipments.pluck(:name)).to eq(["Cutter"])
      end

      # Equipment has no validation and a foreign key that a form cannot break, so the refusal is stubbed at the
      # model's boundary.
      it "stores no make, copied category or counter when the equipment copy is refused" do
        allow(Equipment).to receive(:create!).and_raise(ActiveRecord::RecordInvalid.new(Equipment.new))
        expect { post_make }.not_to(change { [Repository.count, Photo.count, Category.count, Equipment.count] })
        expect(response).to have_http_status(:ok)
        expect(flash[:alert]).to eq("The make was not saved.")
        expect_no_copies_stored
        expect(original.reload.make).to eq(0)
        expect(maker.reload.reputation).to eq(0)
      end

      it "stores no make or copy when the original's make counter cannot be raised" do
        original.update!(make: 2_147_483_647)
        post_make
        expect(response).to have_http_status(:internal_server_error)
        expect_no_copies_stored
        expect(maker.reload.reputation).to eq(0)
      end

      it "stores no make or copy when the maker's reputation cannot be raised" do
        maker.update!(reputation: 2_147_483_640)
        post_make
        expect(response).to have_http_status(:internal_server_error)
        expect_no_copies_stored
        expect(original.reload.make).to eq(0)
        expect(maker.reload.reputation).to eq(2_147_483_640)
      end
    end

    it "creates the make from the images[] files the form posts" do
      content_login!(maker)
      params = { repository: { title: "From Form", description: "x" },
                 images: [content_png_upload, content_png_upload] }
      expect { post makes_create_path(owner.username, original.id), params: params }
        .to change(Repository, :count).by(1)
      made = Repository.find_by(title: "From Form")
      expect(made.photos.count).to eq(2)
      expect(response).to redirect_to("/#{maker.username}/#{made.slug}")
    end

    it "rejects a non-image among the posted images[] and saves nothing" do
      content_login!(maker)
      params = { repository: { title: "Bad Form", description: "x" }, images: [content_stl_upload] }
      expect { post makes_create_path(owner.username, original.id), params: params }
        .not_to change(Repository, :count)
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to start_with("The make was not saved.")
    end

    it "re-renders new with a validation message when no photos are sent" do
      content_login!(maker)
      params = { repository: { title: "No Photo", description: "x" } }
      expect { post makes_create_path(owner.username, original.id), params: params }
        .not_to change(Repository, :count)
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to start_with("The make was not saved.")
      expect(flash[:alert]).to include("A project must have between 1 and 10 photos")
      expect(original.reload.make).to eq(0)
      expect(maker.reload.reputation).to eq(0)
    end

    it "an invalid make (blank title) re-renders new with 200 and an alert" do
      content_login!(maker)
      expect { post makes_create_path(owner.username, original.id), params: make_params(title: "") }
        .not_to change(Repository, :count)
      expect(response).to have_http_status(:ok)
      expect(flash[:alert]).to eq("The make was not saved. Project title is required.")
      expect(original.reload.make).to eq(0)
    end

    it "rejects a photo over the size limit and saves nothing" do
      content_login!(maker)
      big = content_png_upload_of_size(Photo::MAX_IMAGE_SIZE + 1)
      expect do
        post makes_create_path(owner.username, original.id), params: make_params(image: big)
      end.not_to change(Repository, :count)
      expect(flash[:alert]).to include("larger than 10 MB")
    end

    it "rejects a non-image photo" do
      content_login!(maker)
      expect do
        post makes_create_path(owner.username, original.id), params: make_params(image: content_stl_upload)
      end.not_to change(Repository, :count)
    end

    it "redirects with the parameter_missing alert when the repository root is absent" do
      content_login!(maker)
      post makes_create_path(owner.username, original.id), params: { title: "x" }
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to include("repository")
    end

    context "on a private original" do
      let!(:secret) { create(:repository, :private, owner: owner, title: "Hush", users: [owner]) }
      let(:secret_params) do
        { repository: { title: "Leak", description: "d", photos_attributes: { "0" => { image: content_png_upload } } } }
      end

      it "refuses new and create without the password" do
        content_login!(maker)
        get makes_new_path(owner.username, secret.id)
        # makes run the shared private-repository gate
        expect(response).to redirect_to(password_entry_repository_path(owner.username, secret.id))
        expect { post makes_create_path(owner.username, secret.id), params: secret_params }
          .not_to change(Repository, :count)
        expect(response).to redirect_to(password_entry_repository_path(owner.username, secret.id))
      end

      it "checks a project in the same order as its own pages" do
        content_login!(maker)
        [owner.username, "somebody-else"].each do |name|
          get makes_new_path(name, secret.id)
          expect(response).to redirect_to(password_entry_repository_path(name, secret.id))
          expect { post makes_create_path(name, secret.id), params: secret_params }.not_to change(Repository, :count)
          expect(response).to redirect_to(password_entry_repository_path(name, secret.id))
        end
      end

      it "answers 404 under another name once the project is open to the caller" do
        content_login!(owner)
        get makes_new_path("somebody-else", secret.id)
        expect(response).to have_http_status(:not_found)
        expect { post makes_create_path("somebody-else", secret.id), params: secret_params }
          .not_to change(Repository, :count)
        expect(response).to have_http_status(:not_found)
      end

      it "lets the owner, a collaborator, admin and a user who entered the password make it" do
        secret.update_columns(password: BCrypt::Password.create("open-sesame"))
        collaborator = create(:user, :regular_user)
        secret.users << collaborator
        [owner, collaborator].each do |u|
          content_login!(u)
          get makes_new_path(owner.username, secret.id)
          expect(response).to have_http_status(:ok)
        end
        content_login!(maker)
        post pass_authenticate_repository_path(owner.username, secret.id), params: { password: "open-sesame" }
        expect { post makes_create_path(owner.username, secret.id), params: secret_params }
          .to change(Repository, :count).by(1)
        content_sign_in_as(:admin)
        get makes_new_path(owner.username, secret.id)
        expect(response).to have_http_status(:ok)
      end
    end
  end
end
