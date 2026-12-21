# frozen_string_literal: true

module CertificationsHelper
  def certification_status(level)
    config = TrainingLevel.status_look(level) || { color: 'black', icon: '🐥' }
    label = level.presence || 'Newbie'

    content_tag(
      :span,
      "#{config[:icon]} #{label}",
      style: "color: #{config[:color]}; white-space: nowrap"
    )
  end
end
