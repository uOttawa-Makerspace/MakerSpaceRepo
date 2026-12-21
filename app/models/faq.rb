# frozen_string_literal: true

class Faq < ApplicationRecord
  include Translatable

  translates :title, :body, prefix: "localized_"

  validates :title_en, presence: true
  validates :title_fr, presence: true
  validates :body_en, presence: true
  validates :body_fr, presence: true
  validates :order, numericality: { only_integer: true, allow_nil: true }
  default_scope { order :order }

  # Numbers the FAQs in the order of `client_ids`, then the rest in their current order. The ids come from the
  # client: anything that is not the id of a FAQ is ignored. Only the position is written, in one transaction, so
  # an entry whose other fields no longer validate still moves and a failure leaves the old order whole.
  def self.reorder!(client_ids)
    current = all.to_a.index_by(&:id)
    ranked = (Array(client_ids).map(&:to_i) & current.keys) | current.keys
    transaction do
      ranked.each_with_index do |id, position|
        current[id].order = position
        current[id].save!(validate: false)
      end
    end
  end
end
