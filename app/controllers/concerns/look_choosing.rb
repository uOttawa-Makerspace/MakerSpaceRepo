# frozen_string_literal: true

# An action that turns a new look (NewLook) on or off for one person, as "on" says: "1" or "0". The action answers
# 400 to anything else (on_or_off?). While an admin has decided for everyone nothing is stored.
module LookChoosing
  extend ActiveSupport::Concern

  private

  # A missing "on" raises, as any missing parameter does.
  def on_or_off?
    params.expect(:on) unless params.key?(:on)
    %w[0 1].include?(params[:on])
  end

  # True when the choice was taken; false, with the reason in flash[refusal], while it is decided for everyone.
  def choose_look(look, person, refusal: :alert)
    if look.choosable?
      look.choose(person, params[:on] == "1")
      true
    else
      flash[refusal] = t("new_look.decided")
      false
    end
  end
end
