# Names of users on staff and admin pages that still show a deleted account's owner (see DisplayUser). The user passed in
# is a display_<name> record, so it can be a soft-deleted account.
module DisplayUserHelper
  # Staff and admin pages: the real name, marked when the account is deleted. Nil for no user.
  # attribute picks what is shown (:name, or :username on pages that list usernames).
  def staff_user_name(user, attribute: :name)
    return if user.nil?

    DisplayUser.marked(user.public_send(attribute), deleted: user.deleted?)
  end

  # For a page that staff and other people open: the block, which shows the person, or for anyone but staff the
  # neutral label once the account is deleted.
  def viewer_user_label(user)
    return t("users.deleted_user") if user&.deleted? && !current_user.staff?

    yield
  end

  # A link to the profile; a deleted account's profile is for admins only, so it is plain text
  # (in a span carrying the same class, when one is given, so it looks like the live links).
  # link_class is for what only a link may look like, such as the link colour; the plain name does not get it.
  def staff_user_link(user, attribute: :name, link_class: nil, **options)
    return if user.nil?

    label = staff_user_name(user, attribute: attribute)
    if user.deleted?
      options[:class] ? content_tag(:span, label, class: options[:class]) : label
    else
      classes = class_names(options[:class], link_class).presence
      link_to(label, user_path(user.username), **options, class: classes)
    end
  end
end
