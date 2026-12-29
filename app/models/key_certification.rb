class KeyCertification < ApplicationRecord
  include Ownable
  include SniffedUploadValidation

  include DisplayUser

  belongs_to :user, optional: true
  display_user_for :user
  has_one_attached :pdf_file_1, dependent: :destroy
  has_one_attached :pdf_file_2, dependent: :destroy
  has_one_attached :pdf_file_3, dependent: :destroy
  has_one_attached :pdf_file_4, dependent: :destroy
  has_one_attached :pdf_file_5, dependent: :destroy
  has_one_attached :pdf_file_6, dependent: :destroy
  has_one_attached :pdf_file_7, dependent: :destroy
  has_one_attached :pdf_file_8, dependent: :destroy
  has_one_attached :pdf_file_9, dependent: :destroy
  has_one_attached :pdf_file_10, dependent: :destroy

  TOTAL_NUMBER_OF_FILES = 10
  NUMBER_OF_STAFF_FILES = 9
  NUMBER_OF_SUPERVISOR_FILES = TOTAL_NUMBER_OF_FILES - NUMBER_OF_STAFF_FILES
  PDF_FILE_ATTACHMENTS =
    (1..TOTAL_NUMBER_OF_FILES).to_h { |i| [i, :"pdf_file_#{i}"] }.freeze
  # The attachment rows of every file, for preloading the file counts of many certifications.
  FILE_ATTACHMENTS = PDF_FILE_ATTACHMENTS.values.map { |name| :"#{name}_attachment" }.freeze

  FILE_NAMES = %w[
    WHMIS
    worker-health-and-safety-awareness
    violence-prevention
    respect-in-the-workplace
    accessibility-standards-for-customer-service
    the-code-and-the-AODA
    dry-lab-risk-management
    health-and-safety-roles-and-responsibilities
    bilingualism
    supervisor-health-and-safety-awareness
  ]

  FILE_URLS = %w[
    https://www.uottawa.ca/about-us/administration-services/office-risk-management/training/whmis/lab/module-1
    https://web47.uottawa.ca/en/lrs/node/1481
    https://web47.uottawa.ca/en/lrs/node/1847
    https://web47.uottawa.ca/en/lrs/node/1602
    https://web47.uottawa.ca/en/lrs/node/1071
    https://web47.uottawa.ca/en/lrs/node/2398
    https://web47.uottawa.ca/en/lrs/node/38516
    https://web47.uottawa.ca/en/lrs/node/38274
    https://web47.uottawa.ca/en/lrs/node/37715
    https://web47.uottawa.ca/en/lrs/node/2082
  ]

  validates :user, presence: true

  validate :validate_files
  validates_sniffed_upload(*PDF_FILE_ATTACHMENTS.values, max_size: DOCUMENT_MAX_SIZE)

  # The name of a slot as the certification forms show it, for example "Worker health and safety awareness".
  def self.file_label(file_number)
    FILE_NAMES[file_number - 1].tr("-", " ").humanize
  end

  # Whether the user may open the page: the owner or an admin.
  def viewable_by?(user)
    owned_or_administered_by?(user)
  end

  def generate_filename(file_number)
    "#{user.name.parameterize}-#{KeyCertification::FILE_NAMES[file_number - 1]}.pdf"
  end

  # The attachment for file number 1..TOTAL_NUMBER_OF_FILES, nil for any other number.
  def pdf_file_at(file_number)
    name = PDF_FILE_ATTACHMENTS[file_number]
    name && public_send(name)
  end

  # Replaces the file in a slot, all or nothing like attach_pdf_uploads.
  # Returns false (with the reason in errors) when the upload is refused.
  def attach_pdf_file(file_number, uploaded_file)
    attach_pdf_uploads({ PDF_FILE_ATTACHMENTS.fetch(file_number) => uploaded_file })
  end

  # Replaces the file of every slot that has an upload in the given params (keyed pdf_file_1 .. pdf_file_10).
  # All or nothing: if any upload is refused, no slot changes, the stored files stay attached and false is
  # returned with the reason in errors. Active Storage writes the new files to storage only after the transaction
  # commits, so a refused attempt stores nothing. The replaced blobs are purged (in a job) only after the commit.
  def attach_pdf_uploads(uploads)
    replaced = []
    # requires_new: inside a caller's transaction a plain Rollback is swallowed and the slots would commit.
    saved = transaction(requires_new: true) { replace_pdf_files(uploads, replaced) } == true
    saved ? purge_after_commit(replaced) : reload
    saved
  end

  def get_key_certs_attached
    count = 0
    (1..NUMBER_OF_STAFF_FILES).each do |i|
      file_param = "pdf_file_#{i}"
      count += 1 if send(file_param).attached?
    end
    count
  end

  def get_supervisor_certs_attached
    count = 0
    ((NUMBER_OF_STAFF_FILES + 1)..TOTAL_NUMBER_OF_FILES).each do |i|
      file_param = "pdf_file_#{i}"
      count += 1 if send(file_param).attached?
    end
    count
  end

  private

  # Runs now when no transaction is open, otherwise after the outermost commit; never if that rolls back.
  def purge_after_commit(blobs)
    ActiveRecord.after_all_transactions_commit { blobs.each(&:purge_later) }
  end

  # Rolls the transaction back at the first refused upload (nil), otherwise true. Collects the replaced blobs.
  def replace_pdf_files(uploads, replaced)
    PDF_FILE_ATTACHMENTS.each do |number, param|
      next if uploads[param].blank?

      attachment = pdf_file_at(number)
      replaced << attachment.blob if attachment.attached?
      raise ActiveRecord::Rollback unless attachment.attach(uploads[param])

      rename_new_blob(attachment, number)
    end
    true
  end

  # Names the stored file after the user and the slot. A plain column write: saving the blob would touch the
  # record again, and Active Storage then never writes the file to storage when the transaction commits.
  def rename_new_blob(attachment, file_number)
    attachment.blob.update_column(:filename, generate_filename(file_number))
  end

  # One error per slot that holds a file that is not a PDF, naming the slot as the form labels it.
  def validate_files
    PDF_FILE_ATTACHMENTS.each do |number, name|
      attachment = public_send(name)
      next unless attachment.attached? && attachment.content_type != "application/pdf"

      errors.add(:base, :not_a_pdf, slot: self.class.file_label(number))
    end
  end
end
