# The locker product as Shopify gave it (see LockerOption.locker_product_info): its details and its variants, each
# with its price, keyed by variant gid. Shopify may not answer; the product then has no details and no variants, so
# every price is unknown, and the pages say so instead of failing or showing an empty price.
class LockerProduct
  # +info+ is LockerOption.locker_product_info: nil when no product is linked or Shopify did not answer.
  def initialize(info, linked:)
    @info = info || {}
    @linked = linked
  end

  # A product is linked but Shopify did not give its details.
  def unavailable?
    @linked && @info.empty?
  end

  # A product detail (:title, :status, :id, :image), nil when unknown.
  delegate :[], to: :@info

  def variants
    @info[:variants] || {}
  end

  # The variant for a locker size's gid ({ id:, displayName:, title:, price:, sku:, image: }), {} when unknown.
  def variant(gid)
    variants.fetch(gid, {})
  end

  # The variant's price as Shopify gave it ("12.34"), nil when unknown.
  def price(gid)
    variant(gid)[:price]
  end
end
