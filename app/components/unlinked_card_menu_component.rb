# frozen_string_literal: true

# A dropdown for a user who has no card: one button per unlinked card that links that card to
# the user through the staff dashboard's link action, saying where and how long ago the card was
# last tapped. cards are Rfid.recent_unset_with_space pairs. The menu is a fixed-position popup so
# a scrolling table does not clip it, and has no pointer, which would cover its button.
class UnlinkedCardMenuComponent < ViewComponent::Base
  def initialize(user:, cards:, menu_id:, small: false)
    super()
    @user = user
    @cards = cards
    @menu_id = menu_id
    @small = small
  end

  private

  attr_reader :user, :cards, :menu_id

  def toggle_class
    ["btn btn-outline-danger dropdown-toggle", ("btn-sm" if @small)].compact.join(" ")
  end

  def card_label(card, space)
    t("users.unlinked_card_menu.tapped_at", space: space&.name || t("users.unlinked_card_menu.unknown_space"),
                                            time: helpers.time_ago_in_words(card.updated_at))
  end

  def link_path(card)
    helpers.staff_dashboard_link_rfid_path(user_id: user.id, card_number: card.card_number)
  end
end
