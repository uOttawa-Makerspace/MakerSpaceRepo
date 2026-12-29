class GoogleCalendarChannel < ApplicationRecord
  scope :active, -> { where("expires_at > ?", Time.current) }

  validates :channel_id, presence: true, uniqueness: true
  validates :resource_id, presence: true
  validates :expires_at, presence: true

  # Google issues a channel for 7 days. The daily 3am renewal (GoogleCalendar::WebhookRegistrar.renew!) replaces it
  # once it has 3.5 days or less left: on day 4 of its week, when 3 days are left (on day 3, 4 are left). A lead of
  # whole days would put the day's run within seconds of the boundary, so whether it renewed would depend on those
  # seconds. The 12 hours keep the boundary away from 3am (and from the 1-hour clock changes), so day 4 always
  # renews, and if the runs of days 4 and 5 are both missed, day 6 still renews before the channel expires.
  RENEWAL_LEAD = 3.days + 12.hours

  # True when no channel stays live beyond the lead time (none at all, all expired, or all about to expire).
  def self.renewal_due?
    !where("expires_at > ?", RENEWAL_LEAD.from_now).exists?
  end

  def self.current
    active.order(expires_at: :desc).first
  end

  # Google echoes the token given at registration in X-Goog-Channel-Token on every push. It is derived from the
  # channel id with the app's secret key, so each channel has its own and nothing needs storing.
  def self.token_for(channel_id)
    key = Rails.application.key_generator.generate_key("google calendar channel token")
    OpenSSL::HMAC.hexdigest("SHA256", key, channel_id.to_s)
  end

  # A push is accepted for a live channel whose resource id matches and whose token is the one issued for it.
  def self.valid_channel?(channel_id, resource_id, token)
    return false if channel_id.blank? || resource_id.blank? || token.blank?

    channel = active.find_by(channel_id: channel_id, resource_id: resource_id)
    channel.present? && ActiveSupport::SecurityUtils.secure_compare(token.to_s, token_for(channel.channel_id))
  end
end