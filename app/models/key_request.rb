class KeyRequest < ApplicationRecord
  include Ownable
  include DisplayUser
  belongs_to :user, class_name: "User", optional: true
  belongs_to :supervisor, class_name: "User", optional: true
  belongs_to :space, optional: true
  display_user_for :user, :supervisor

  enum :user_status, %i[student professor staff], prefix: true, validate: { allow_nil: true }
  # New statuses are appended: the stored integers 0 to 2 must not change.
  enum :status, %i[in_progress waiting_for_approval approved denied], prefix: true

  MAX_DENIAL_REASON_LENGTH = 1000

  validates :denial_reason, length: { maximum: MAX_DENIAL_REASON_LENGTH }

  # Whether the user may open the request page: its owner or an admin.
  def viewable_by?(user)
    owned_or_administered_by?(user)
  end

  # The owner may change a request while it is being filled in, or after an admin denied it.
  def editable_by_owner?
    status_in_progress? || status_denied?
  end

  # Submits a request that is being filled in, or resubmits a denied one for approval. The denial
  # reason is cleared only when the resubmission is saved. A request already waiting or approved
  # is left as it is. Locks like deny, so of two simultaneous submissions only one returns true.
  def submit
    with_lock do
      editable_by_owner? && update(status: :waiting_for_approval, denial_reason: nil)
    end
  end

  # Saves what the owner typed in the form, under the same lock as submit, so a request submitted meanwhile
  # is not changed. A request that may no longer be edited is refused without errors.
  def save_answers(answers)
    with_lock do
      editable_by_owner? && update(answers)
    end
  end

  # An admin's approval of a waiting request; true only for the call that changed it (see answer_while_waiting).
  def approve
    answer_while_waiting(status: :approved)
  end

  # An admin's refusal of a waiting request, with the reason they typed (kept until resubmission).
  def deny(reason)
    answer_while_waiting(status: :denied, denial_reason: reason.to_s.strip.presence)
  end

  # The request is locked and re-read first, so of two answers given at the same moment only one changes
  # the row and returns true. The other one leaves no errors.
  def answer_while_waiting(changes)
    with_lock do
      status_waiting_for_approval? && update(changes)
    end
  end
  private :answer_while_waiting

  NUMBER_OF_QUESTIONS = 14
  QUESTIONS = [
    "The university of Ottawa's Emergency number is the following:",
    "The nearest fire extinguisher is mounted in the following location:",
    "The building fire alarm system can be activated at the nearest fire alarm pull station located:",
    "All individuals must know the nearest primary and secondary escape routes from their room. An evacuation plan showing these escape routes from the building is in the following location:",
    "The nearest first aid kit is in the following location:",
    "The nearest designated first-aider is in the following location:",
    "A list of all designated first aiders is in the following location:",
    "Information concerning the Faculty's Health and Safety staff members can be found online. The Health, Safety and Risk Manager for theFaculty of Engineering is:",
    "The Office of Risk Management's Health and safety committee webpage lists the names of all committee members. My representative on the Office Functional Occupational Health and Safety Committee or the Laboratory Functional Occupational Health and Safety Committee is:",
    "The nearest emergency eyewash station is in the following location:",
    "The nearest safety shower is in the following location",
    "The nearest spill kit is in the following location:",
    "Personal Protective Equipment (i.e. respirator, face shield, cold gloves, blast shield, etc.) can be found in the following location:",
    "The following hazards, for which training is required, are present in the laboratory (i.e. laser, x-ray diffraction, high voltage, high pressure, flame photometer, NMR, high vacuum pump, etc.):"
  ]

  validates :user, presence: true
  # Only a newly chosen supervisor is checked (as JobOrder's assignee), so an old request whose supervisor
  # is no longer an admin, or whose account was deleted, stays valid.
  validates :supervisor, presence: true, if: :supervisor_to_check?
  validate :supervisor_must_be_admin, if: :supervisor_to_check?
  validates :space, presence: true
  validates :user_status, presence: true

  validates :phone_number,
            :emergency_contact_phone_number,
            format: {
             # Got regex from here: https://stackoverflow.com/questions/16699007/regular-expression-to-match-standard-10-digit-phone-number
              with: /\A(\+\d{1,2}\s?)?\(?\d{3}\)?[\s.\-]?\d{3}[\s.\-]?\d{4}\z/,
              message: :invalid_phone
            }

  validates :student_number,
            :emergency_contact,
            presence: {
              message: :student_number_and_emergency_contact_required
            }

  validates :read_lab_rules,
            :read_policies,
            :read_agreement,
            acceptance: {
              accept: true,
              message: :rules_not_accepted
            },
            unless: :editable_by_owner?

  (1..KeyRequest::NUMBER_OF_QUESTIONS).each do |i|
    validates "question_#{i}".to_sym,
              presence: {
                message: :question_required,
                question_number: i
              },
              unless: :editable_by_owner?
  end

  private

  def supervisor_to_check?
    supervisor_id.nil? || will_save_change_to_supervisor_id?
  end

  # A missing account is the presence check's to name.
  def supervisor_must_be_admin
    errors.add(:supervisor, :not_admin) unless supervisor.nil? || supervisor.admin?
  end
end
