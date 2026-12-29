# frozen_string_literal: true

module Admin::UsersHelper
  # How many rows each list on the admin user inspection shows.
  INSPECTION_ROWS = 10

  # A date (or date and time) in an admin format, or a dash when there is none.
  def admin_time(time, format: :admin_date)
    time ? l(time, format: format) : "—"
  end

  # The names as a sentence ("A, B and C"), or "None".
  def admin_sentence_or_none(names)
    names.any? ? names.to_sentence : t("admin.users.inspections.none")
  end

  # The stored role (not a previewed one) in the page language.
  def admin_role_label(user)
    t("admin.users.roles.#{user.role.presence || 'none'}")
  end

  def rfid_options_list(rfids, user)
    readers = PiReader.readers_by_mac(rfids.map(&:mac_address))
    list =
      rfids.map do |r|
        if r.mac_address.present?
          location = readers[r.mac_address]&.pi_location
          location =
            if location.nil?
              " - #{r.mac_address}"
            else
              " - #{location} [#{r.mac_address}]"
            end
        end
        label =
          "#{r.card_number} (#{t('admin_area.time_ago', time: time_ago_in_words(r.created_at))})#{location}"
        [label, r.id]
      end
    name = (user.rfid ? t("admin_area.users.rfid_current", card: user.rfid.card_number) : t("admin_area.users.rfid_unset"))
    list.unshift([name, nil])
  end

  # The user search filters: a label in the page language for each value the search accepts.
  def admin_user_search_filters
    Admin::UsersController::SEARCHABLE_FILTERS.map { |filter| [t("admin_area.users.filters.#{filter.downcase}"), filter] }
  end
end
