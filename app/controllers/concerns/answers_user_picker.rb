# frozen_string_literal: true

# The typeahead answer of a "choose a user" picker: the users User.picker_search offers the viewer for
# the term, as rows of the given columns. Which of name and username a viewer gets is User.picker_fields.
module AnswersUserPicker
  private

  # Renders { users: [...] } with the rows of user_picker_rows.
  def render_user_picker(term, *columns, scope: User)
    render json: { users: user_picker_rows(term, *columns, scope: scope) }
  end

  # The bare list of rows, each reduced to `columns`. `scope` narrows who can be offered.
  def user_picker_rows(term, *columns, scope: User)
    # as_json(only:) keeps a row to its columns: a selection without id would otherwise carry id: null.
    scope.picker_search(term, current_user).select(*columns).as_json(only: columns)
  end

  # The columns a row carries for this viewer: the given leading ones, then name and username as
  # User.picker_fields allows.
  def viewer_picker_columns(*leading)
    [*leading, *User.picker_fields(current_user)]
  end
end
