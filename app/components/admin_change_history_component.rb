# frozen_string_literal: true

# The change history of member accounts as a table, newest first, on the change history page and the
# admin user page. show_subject: whether each row names the member it is about.
class AdminChangeHistoryComponent < ViewComponent::Base
  def initialize(changes:, show_subject:)
    super()
    @changes = changes
    @show_subject = show_subject
  end
end
