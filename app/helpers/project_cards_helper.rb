# frozen_string_literal: true

# What a project's card says under its title and in its footer.
module ProjectCardsHelper
  # The start of a repository's description as plain text, up to its first line break; empty without one.
  def card_summary(repository)
    strip_tags(sanitize(repository.description.to_s.truncate(250).split('<br>').first))
  end

  # "by" and a link to the author's profile, or the deleted-user label without an author (a deleted account is
  # not loaded).
  def card_byline(user)
    byline = if user
               safe_join([t('common.by'), ' ', link_to(user.username, user_path(user.username))])
             else
               t('users.repositories.by_deleted_user')
             end
    tag.span(byline, class: 'fw-bolder me-auto')
  end

  # The day a project was added, short in the page's language, with the full date as its hint.
  def card_date(time)
    date = time.to_date
    tag.span(l(date, format: :card), title: l(date, format: :long))
  end
end
