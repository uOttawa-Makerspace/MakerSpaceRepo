# frozen_string_literal: true

# The typeahead answer of a "choose a user" picker: the users User.picker_search offers the viewer for
# the term, as rows of the given columns. A staff viewer also gets the name; everyone gets the username.
module AnswersUserPicker
  private

  # Renders { users: [...] }, or the bare list with wrapped: false. `scope` narrows who can be offered.
  def render_user_picker(term, *columns, scope: User, wrapped: true)
    # as_json(only:) keeps a row to its columns: a selection without id would otherwise carry id: null.
    rows = scope.picker_search(term, current_user).select(*columns).as_json(only: columns)
    render json: wrapped ? { users: rows } : rows
  end

  # The columns a row carries for this viewer: the given leading ones, the name for staff, the username.
  def viewer_picker_columns(*leading)
    [*leading, *(:name if current_user.staff?), :username]
  end
end
