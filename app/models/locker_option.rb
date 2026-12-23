# Stores admin configuration for lockers. Right now it's just the link to the
# locker product on shopify, but later on we'll have lockers for different
# semesters.
class LockerOption < ApplicationRecord
  validates :name, uniqueness: true, presence: true
  normalizes :name, with: ->(name) { name.strip.downcase }

  class LockerProductMissing < StandardError; end

  LOCKER_PRODUCT_LINK = 'locker_product_link'.freeze
  LOCKERS_ENABLED = 'lockers_enabled'.freeze

  validates :value,
            format: {
              with: %r{\Agid://shopify/Product/[0-9]+\z}
            },
            if: -> { name == LOCKER_PRODUCT_LINK }

  # Store the main product GID for a shopify product. This used to be a public
  # facing link, but we delisted the locker product and now can't access without
  # admin auth. A value that is not a product gid raises ActiveRecord::RecordInvalid.
  def self.locker_product_link=(link)
    find_or_create_by(name: LOCKER_PRODUCT_LINK).update!(value: link)
  end

  def self.locker_product_link
    find_or_create_by(name: LOCKER_PRODUCT_LINK).value
  end

  # The linked locker product for the pages: its variants and prices, or unavailable when Shopify did not answer.
  def self.locker_product
    LockerProduct.new(locker_product_info, linked: locker_product_link.present?)
  end

  # Returns the price plus some extra data for views
  def self.locker_product_info
    return unless locker_product_link

    product = Payments::ShopifyCatalog.product(locker_product_link)
    raise LockerProductMissing, "Shopify has no product for the locker product link" unless product

    {
      title: product['title'],
      status: product['status'],
      id: product['id'],
      image: first_photo(product['media']),
      variants:
        product['variants']['nodes'].each_with_object({}) do |node, memo|
          memo[node['id']] = {
            id: node['id'],
            displayName: node['displayName'],
            title: node['title'],
            price: node['price'],
            sku: node['sku'],
            image: first_photo(node['media'])
          }
        end
    }
  rescue StandardError => e
    # The lockers pages render without product details (LockerProduct treats nil as "Shopify not answering").
    HandledError.report(e, source: "locker_option.locker_product_info")
    nil
  end

  # The address of the first photo in the `media` of a product or of a variant, as
  # Payments::ShopifyCatalog.product_query asks for it; nil without one.
  def self.first_photo(media)
    media['nodes'].first&.dig('preview', 'image', 'url')
  end
  private_class_method :first_photo

  # Sitewide locker disable switch
  def self.lockers_enabled=(enabled)
    # HACK: force bool
    if enabled
      find_or_create_by(name: LOCKERS_ENABLED).update(value: 't')
    else
      find_or_create_by(name: LOCKERS_ENABLED).update(value: 'f')
    end
  end

  def self.lockers_enabled
    find_or_create_by(name: LOCKERS_ENABLED).value == 't'
  end
end
