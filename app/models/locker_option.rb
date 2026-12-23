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
    store_setting(LOCKER_PRODUCT_LINK, link)
  end

  def self.locker_product_link
    setting_value(LOCKER_PRODUCT_LINK)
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
    store_setting(LOCKERS_ENABLED, enabled ? 't' : 'f')
  end

  def self.lockers_enabled
    setting_value(LOCKERS_ENABLED) == 't'
  end

  # Reading stores nothing: a setting without a row has no value.
  def self.setting_value(name)
    find_by(name: name)&.value
  end

  # Saves a setting, creating its row the first time. The insert leaves a row that is already there
  # (ON CONFLICT DO NOTHING on the unique name), so two first writes at once make one row and each then saves its value
  # in it. find_or_create_by is not enough: when the other row is stored between its read and its uniqueness
  # validation, it answers an unsaved record. A value the model refuses raises.
  def self.store_setting(name, value)
    insert({ name: name }, unique_by: :name) # rubocop:disable Rails/SkipsModelValidations -- the name is one of the constants
    find_by!(name: name).update!(value: value)
  end
  private_class_method :setting_value, :store_setting
end
