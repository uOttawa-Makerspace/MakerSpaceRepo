# frozen_string_literal: true
include ActionView::Helpers::DateHelper

class RfidController < SessionsController
  # the controller is named "rfid", so ParamsWrapper would nest a JSON
  # tap's params under :rfid and a tap without an rfid key made params[:rfid] a hash.
  wrap_parameters false

  # The tap boxes (frozen firmware) send no CSRF token and no session cookie; they are
  # authenticated by a registered reader's MAC (tap_reader). A tap that comes with a
  # cookie session (the React app's staff path) is authenticated by that cookie, so
  # it stays CSRF-checked (or goes through the legacy JSON exemption).
  # One condition, not `only:` + `if:`: a skip with both is applied when EITHER holds.
  skip_forgery_protection if: :tap_without_session?

  before_action :signed_in, only: %i[get_unset_rfids]
  before_action :grant_access, only: %i[get_unset_rfids]

  # 60 taps/min per reader (mac AND source IP: a real reader taps from a
  # fixed IP, so a request for the same MAC from another address
  # has its own bucket and does not use up the reader's) or per staff user, plus a coarse
  # 600/min per-IP ceiling (readers may share one NAT egress IP).
  RATE_LIMITED = -> { render json: { error: "Too many requests" }, status: :too_many_requests }
  # The per-reader limit runs FIRST: its 429 halts the chain, so a reader looping past 60/min does not
  # also count against the shared per-IP ceiling (readers behind one NAT egress IP would otherwise lose
  # the ceiling to one misbehaving reader). The per-reader counter rows this creates are bounded: each key
  # digests the identifier (fixed length) and expires when its 1-minute window ends, and prune! deletes
  # expired rows every 5 minutes, so one IP leaves at most (its request rate x (the window + the prune
  # interval)) rows of fixed length.
  rate_limit to: 60, within: 1.minute, only: :card_number, name: "tap",
             by: -> { tap_rate_limit_key }, with: RATE_LIMITED
  rate_limit to: 600, within: 1.minute, only: :card_number, name: "tap-ip",
             by: -> { request.remote_ip }, with: RATE_LIMITED

  # Rejected taps (unknown MAC, 401) are counted per IP and capped much tighter,
  # to slow brute-forcing of a reader's MAC. Only rejections count, so a real
  # reader on the same IP is never throttled by them.
  REJECTED_TAPS_PER_MINUTE = 10

  # Shows the list of student cards tapped for staff members to link to newly
  # signed up users
  def get_unset_rfids
    rfids = []
    Rfid
      .unlinked_for(@user)
      .first(5)
      .each do |card|
        rfids << {
          cardNumber: card.card_number,
          tappedAt:
            "Tapped at #{PiReader.find_by_mac(card.mac_address).space.name} #{time_ago_in_words(card.updated_at)} ago"
        }
      end
    render json: rfids
  end

  # Notify server of a student card tap. Two callers:
  # - Raspberry Pi readers (frozen firmware): JSON {rfid, mac_address}, no
  #   credentials. Accepted only when mac_address belongs to a PiReader an admin
  #   registered; the reader's space decides where the tap lands.
  # - The React app: a staff/admin session or Bearer JWT with {rfid, space_id}.
  def card_number
    tap_start = Time.current

    card = params[:rfid] if params[:rfid].is_a?(String)
    pi_reader = tap_reader
    staff = tap_staff?
    mac_address = tap_mac

    # no staff auth and no registered reader -> no PiReader, Rfid,
    # LabSession or broadcast; only the bounded unregistered-reader trace is
    # logged (one row per MAC per hour, not broadcast).
    # A reader with no space (e.g. legacy rows the old self-registration created
    # for any MAC) is not registered until an admin associates it with a space.
    unless staff || pi_reader&.space
      return render json: { error: "Too many requests" }, status: :too_many_requests if rejected_taps_exceeded?

      TapBoxLog.log_unknown_reader(mac_address: tap_mac_address)
      return render json: { error: "Unauthorized" }, status: :unauthorized
    end

    TapBoxLog.log_card_tap(
      card_number: card,
      mac_address: mac_address,
      space_id_param: params[:space_id]
    )

    # --- Resolve space ---
    # A staff tap names its space with space_id and never takes it from a reader's mac_address; a reader tap
    # (no session) takes it from the registered reader.
    space = staff ? staff_requested_space : pi_reader.space
    return if staff_space_refused?(space)

    space_id = space&.id

    unless space_id
      TapBoxLog.log_no_space_resolved(card_number: card, mac_address: mac_address)
      return render json: { new_rfid: "Error, missing space_id or mac_address param" }, status: :unprocessable_content
    end

    result = RfidTap.call(card: card, space: space, mac_address: mac_address, tap_start: tap_start)
    case result.outcome
    when :sign_in, :sign_out
      render json: signed_response(result), status: :ok
    when :unlinked_card
      render json: { error: "Temporary RFID already exists" }, status: :unprocessable_content
    when :new_card
      render json: { new_rfid: "Temporary RFID created" }, status: :unprocessable_content
    else
      render json: { new_rfid: "Error, requires rfid param" }, status: :unprocessable_content
    end
  end

  def update_kiosk(space_id)
    @space = Space.find(space_id)
    @certifications_on_space =
      proc do |user, space_id|
        user
          .certifications
          .joins(:training, training: :spaces)
          .where(trainings: { spaces: { id: space_id } })
      end
    @all_user_certs = proc { |user| user.certifications }
  end

  private

  # What the tap box sends as its identifier, bounded by PiReader.tap_identifier (the rule registration
  # uses too): after leading and trailing whitespace is stripped, anything longer than 64 characters or
  # with a space, control or other invisible character is treated as missing, as a
  # hash/array param already is: no reader matches it, it is counted against the caller's IP only, and
  # nothing stores it. (The rate-limit key digests it, so its length is fixed whatever the input.)
  def tap_mac_address
    return @tap_mac_address if defined?(@tap_mac_address)

    @tap_mac_address = PiReader.tap_identifier(params[:mac_address])
  end

  def staff_requested_space
    Space.find_by(id: params[:space_id].to_s) if tap_staff? && params[:space_id].present?
  end

  # A signed-in staff tap works only in a space the staff member may work in (User#can_work_in?). Reader taps have
  # no session, so they never reach this.
  def staff_space_refused?(space)
    return false if !tap_staff? || space.nil? || current_user.can_work_in?(space)

    render json: { error: I18n.t("errors.staff.space_not_assigned") }, status: :forbidden
    true
  end

  def tap_without_session?
    action_name == "card_number" && session_user.nil?
  end

  def tap_reader
    return @tap_reader if defined?(@tap_reader)

    @tap_reader = tap_mac_address && PiReader.find_by_mac(tap_mac_address)
  end

  def tap_staff?
    return @tap_staff if defined?(@tap_staff)

    @tap_staff = signed_in? && current_user.staff?
  end

  # The MAC stored on LabSession/Rfid/TapBoxLog rows: the registered reader's own
  # value (so it matches PiReader exactly), else the normalized param.
  def tap_mac
    tap_reader&.pi_mac_address || tap_mac_address
  end

  def rejected_taps_exceeded?
    count = RateLimitCounter.increment("rate-limit:rfid:rejected:#{request.remote_ip}", 1, expires_in: 1.minute)
    count > REJECTED_TAPS_PER_MINUTE
  end

  def tap_rate_limit_key
    if tap_staff?
      "staff:#{current_user.id}"
    elsif tap_mac_address
      "mac:#{Digest::SHA256.hexdigest(tap_mac_address)[0, 32]}|ip:#{request.remote_ip}"
    else
      "ip:#{request.remote_ip}"
    end
  end

  # The React app (staff taps) reads only `success`. A registered reader's tap box (ESP32
  # firmware) also reads the card owner's has_membership, has_shop_fundamentals and
  # signed_consent_form to signal them at sign in; a missing key reads as false there.
  def signed_response(result)
    payload = { success: result.success_message }
    return payload if tap_staff?

    user = result.user
    payload.merge(
      has_membership: user.has_active_membership?,
      has_shop_fundamentals: user.shop_fundamentals_certified?,
      signed_consent_form: user.signed_walk_in_safety_sheet?
    )
  end

  def grant_access
    return if current_user.staff?
    flash[:alert] = "You cannot access this area."
    redirect_to root_path
  end
end