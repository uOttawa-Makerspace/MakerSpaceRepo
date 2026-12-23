# Display-only lookups of the users a record points at, deleted accounts included. The ordinary
# association (user, supervisor, ...) goes through User's default scope and so is nil for a deleted
# account, which is what mail, permissions and queries want. Staff and admin pages show the person
# anyway, through display_<name>; never use these to decide who may do something.
#
#   display_user_for :user, :supervisor   # display_user (user_id), display_supervisor (supervisor_id)
#   display_users_for :users               # display_users, the same list as :users with deleted accounts
#
# Reports name and count the same way (see ReportGenerator).
module DisplayUser
  extend ActiveSupport::Concern

  # A name or username as a reader is shown it: marked when the account is deleted, in the reader's language
  # unless a locale is given.
  def self.marked(label, deleted:, locale: nil)
    deleted ? I18n.t("users.deleted_account", name: label, locale: locale) : label
  end

  # The email that staff lists and their spreadsheets show for a person: none for a deleted account, or for nobody.
  def self.staff_email(user)
    user.email if user && !user.deleted?
  end

  class_methods do
    def display_user_for(*names)
      names.each do |name|
        belongs_to :"display_#{name}", -> { unscope(where: :deleted) },
                   class_name: "User", foreign_key: "#{name}_id", inverse_of: false, optional: true
      end
    end

    # For has_and_belongs_to_many lists of users, declared after the list itself. Read it, never write through it.
    def display_users_for(*names)
      names.each do |name|
        # The same join table as the list it mirrors, which has no join model to go through.
        has_and_belongs_to_many :"display_#{name}", -> { unscope(where: :deleted) }, # rubocop:disable Rails/HasAndBelongsToMany
                                class_name: "User", join_table: reflect_on_association(name).join_table
      end
    end
  end
end
