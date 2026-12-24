# frozen_string_literal: true

# The coloured message box (Bootstrap "alert"): flash messages, the announcements bar and the inline notices
# and empty-state messages on a page. The body is the block. A plain string the block returns is escaped;
# only markup marked safe is kept, so markup a user wrote is sanitised before it is passed in.
#
# kind:        the colour, one of KINDS.
# layout:      :default (the box as Bootstrap draws it), :centered (text centred) or :flash (full width,
#              centred, as the flash messages are drawn).
# dismissible: adds the close button, placed before the body. The `close_button` slot replaces that button
#              with the caller's own, placed after the body (the announcements bar posts the dismissal).
#              The slot on an alert that is not dismissible raises.
# role:        nil, "alert" or "status".
#
# A page may also pass the attributes and layout classes of ApplicationComponent (id, data, class: "mb-3").
# An argument outside the lists raises, so a typo shows up in the first spec or page that uses it.
class AlertComponent < ApplicationComponent
  KINDS = {
    success: "alert-success",
    info: "alert-info",
    warning: "alert-warning",
    danger: "alert-danger",
    primary: "alert-primary",
    secondary: "alert-secondary",
    dark: "alert-dark",
    light: "alert-light"
  }.freeze

  # The classes a layout adds before and after the dismissal classes.
  LAYOUTS = {
    default: [[], []],
    centered: [%w[text-center], []],
    flash: [[], %w[col-md-12 text-center]]
  }.freeze

  ROLES = [nil, "alert", "status"].freeze

  # The kind each flash key shows as. A key not listed here shows nothing.
  FLASH_KINDS = {
    "notice" => :success,
    "alert_blue" => :info,
    "alert_yellow" => :warning,
    "alert" => :danger,
    "alert_darkblue" => :primary,
    "alert_gray" => :secondary,
    "alert_darkgray" => :dark,
    "alert_light" => :light
  }.freeze

  renders_one :close_button

  def initialize(kind:, layout: :default, dismissible: false, role: nil, **attributes)
    super(**attributes)
    @kind = choose("kind", KINDS, kind)
    @before, @after = choose("layout", LAYOUTS, layout)
    @dismissible = dismissible
    raise ArgumentError, "unknown role #{role.inspect}" unless ROLES.include?(role)

    @role = role
  end

  def before_render
    raise ArgumentError, "a close button needs dismissible: true" if close_button? && !@dismissible
  end

  private

  attr_reader :role

  def classes
    ["alert", @kind, *@before, *("alert-dismissible fade show".split if @dismissible), *@after].join(" ")
  end

  def default_close?
    @dismissible && !close_button?
  end
end
