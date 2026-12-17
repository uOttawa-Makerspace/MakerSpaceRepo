class KeyCertification < ApplicationRecord
  include Ownable
  include SniffedUploadValidation

  belongs_to :user, optional: true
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

  # Replaces the file in a slot. The record is validated before anything is stored, so a refused upload leaves
  # the stored file in place; the replaced blob is purged only after the new one is saved.
  # Returns false (with the reason in errors) when the upload is refused.
  def attach_pdf_file(file_number, uploaded_file)
    attachment = pdf_file_at(file_number)
    replaced = attachment.blob if attachment.attached?
    return false unless attachment.attach(uploaded_file)

    attachment.blob.update(filename: generate_filename(file_number))
    replaced&.purge_later
    true
  end

  # Replaces the file of every slot that has an upload in the given params (keyed pdf_file_1 .. pdf_file_10).
  # Stops at the first refused upload and returns false; slots replaced before it stay replaced.
  def attach_pdf_uploads(uploads)
    PDF_FILE_ATTACHMENTS.all? do |number, param|
      uploads[param].blank? || attach_pdf_file(number, uploads[param])
    end
  end

  def get_key_certs_attached
    count = 0
    (1..NUMBER_OF_STAFF_FILES).each do |i|
      file_param = "pdf_file_#{i}"
      count += 1 if self.send(file_param).attached?
    end
    count
  end

  def get_supervisor_certs_attached
    count = 0
    ((NUMBER_OF_STAFF_FILES + 1)..TOTAL_NUMBER_OF_FILES).each do |i|
      file_param = "pdf_file_#{i}"
      count += 1 if self.send(file_param).attached?
    end
    count
  end

  private

  # One error per slot that holds a file that is not a PDF, naming the slot as the form labels it.
  def validate_files
    PDF_FILE_ATTACHMENTS.each do |number, name|
      attachment = public_send(name)
      next unless attachment.attached? && attachment.content_type != "application/pdf"

      errors.add(:base, :not_a_pdf, slot: self.class.file_label(number))
    end
  end
end
