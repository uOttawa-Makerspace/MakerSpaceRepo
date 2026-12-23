# frozen_string_literal: true

require "rails_helper"

# A posted file id is taken only for a new upload or a file the record already has (PostedBlobLookup). The request
# specs are in spec/requests/posted_file_ids_request_spec.rb.
RSpec.describe PostedBlobLookup,
  mutant_expression: ["PostedBlobLookup*", "BlobOwners#open_to?", "BlobOwners#new_upload?"] do
  include ActiveSupport::Testing::TimeHelpers

  let(:upload) do
    ActiveStorage::Blob.create_and_upload!(io: File.open(Rails.root.join("spec/support/assets/avatar.png")),
                                           filename: "avatar.png", content_type: "image/png")
  end
  let(:user) { create(:user, :regular_user) }

  def look_up(id, record) = ActiveStorage::Blob.find_signed!(id, record: record)

  it "takes a new upload for any record, saved or not" do
    expect([look_up(upload.signed_id, user), look_up(upload.signed_id, User.new)]).to eq([upload, upload])
  end

  it "takes a file nothing holds for less than a day after its upload" do
    freeze_time
    id = upload.signed_id

    travel(BlobOwners::NEW_UPLOAD_LIFETIME - 1.second)
    expect(look_up(id, user)).to eq(upload)
    travel(1.second)
    expect { look_up(id, user) }.to raise_error(described_class::Refused)
  end

  it "takes a file the record has however old it is" do
    user.avatar.attach(upload)

    travel(1.year)

    expect(look_up(upload.signed_id, user)).to eq(upload)
  end

  it "refuses the id of a file that is gone when a record is named" do
    id = upload.tap(&:purge).signed_id

    expect { look_up(id, user) }.to raise_error(described_class::Refused)
    expect { ActiveStorage::Blob.find_signed!(id) }.to raise_error(ActiveRecord::RecordNotFound)
  end

  it "takes a file the record has, for that record alone" do
    user.avatar.attach(upload)

    expect(look_up(upload.signed_id, user)).to eq(upload)
    [create(:user, :regular_user), User.new].each do |record|
      expect { look_up(upload.signed_id, record) }.to raise_error(described_class::Refused)
    end
  end

  it "compares the kind of record too" do
    user.avatar.attach(upload)
    proposal = create(:project_proposal)
    proposal.id = user.id

    expect { look_up(upload.signed_id, proposal) }.to raise_error(described_class::Refused)
  end

  it "refuses an id that cannot be read" do
    expect { look_up("not-an-id", user) }.to raise_error(described_class::Refused)
  end

  it "leaves a lookup that names no record as Active Storage has it" do
    user.avatar.attach(upload)

    expect(ActiveStorage::Blob.find_signed!(upload.signed_id)).to eq(upload)
    expect { ActiveStorage::Blob.find_signed!("not-an-id") }
      .to raise_error(an_instance_of(ActiveSupport::MessageVerifier::InvalidSignature))
  end

  it "keeps the purpose of the id" do
    id = upload.signed_id(purpose: :other)

    expect(ActiveStorage::Blob.find_signed!(id, record: user, purpose: :other)).to eq(upload)
    expect { look_up(id, user) }.to raise_error(described_class::Refused)
  end
end
