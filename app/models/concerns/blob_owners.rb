# frozen_string_literal: true

# Added to ActiveStorage::Blob (config/initializers/stock_file_guard.rb).
module BlobOwners
  # How long after its upload a stored file that nothing holds counts as a new upload: long enough for a form that is
  # shown again after a refused save. An older one is not a form's upload.
  NEW_UPLOAD_LIFETIME = 24.hours

  # The [record_type, record_id] of every attachment of the stored file, in one query.
  def attachment_owners
    ActiveStorage::Attachment.where(blob_id: id).pluck(:record_type, :record_id)
  end

  # Whether a posted id may attach the file to +record+ (PostedBlobLookup): it is a new upload, or the record has
  # it, alone or with others (a copy of an order shares its files). An unsaved record has no id, so it has no file.
  def open_to?(record)
    owners = attachment_owners
    return new_upload? if owners.empty?

    owners.include?([record.class.polymorphic_name, record.id])
  end

  private

  # Only asked of a file that nothing holds.
  def new_upload?
    created_at > NEW_UPLOAD_LIFETIME.ago
  end
end
