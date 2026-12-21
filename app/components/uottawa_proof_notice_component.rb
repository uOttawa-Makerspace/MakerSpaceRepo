# frozen_string_literal: true

# Tells a user whose price category is a uOttawa one (student, faculty or staff) but who has no
# confirmed @uottawa.ca email how to confirm one, through the existing email change on Account Settings.
# Renders nothing for anyone else.
class UottawaProofNoticeComponent < ViewComponent::Base
  def initialize(user:)
    @user = user
  end

  def render?
    user.uottawa_identity_unproven?
  end

  private

  attr_reader :user

  def identity_label
    t("users.new.form.#{user.identity}")
  end
end
