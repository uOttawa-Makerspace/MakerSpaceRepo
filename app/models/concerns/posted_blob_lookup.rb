# frozen_string_literal: true

# A form attaches only files uploaded for it. Added to the class methods of ActiveStorage::Blob
# (config/initializers/stock_file_guard.rb): assigning a posted id to an attachment looks it up with
# find_signed!(id, record:), and so does the proposal form's photo check (ProjectProposalsController). That id is
# taken only for a new upload or a file the record already has (BlobOwners#open_to?); any other, one whose file is
# gone and one that cannot be read are refused alike. Without a record (serving a file) the lookup is Active
# Storage's own. Code that attaches Blob objects does not pass through here.
module PostedBlobLookup
  # ApplicationController answers it.
  class Refused < ActiveSupport::MessageVerifier::InvalidSignature; end

  def find_signed!(id, record: nil, purpose: :blob_id)
    blob = super
    raise Refused if record && !blob.open_to?(record)

    blob
  rescue ActiveSupport::MessageVerifier::InvalidSignature, ActiveRecord::RecordNotFound
    raise unless record

    raise Refused
  end
end
