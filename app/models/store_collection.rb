# frozen_string_literal: true

# A store collection the homepage links to, read from one collection node of the Shopify catalogue
# (Payments::ShopifyCatalog.makerstore_collections). A node without a handle, a title or an image URL is left out: it
# would link to no collection, have no accessible name, or have no picture to draw.
class StoreCollection < Data.define(:title, :url, :image_url)
  STORE_COLLECTIONS_URL = "https://makerstore.ca/collections/"

  # The usable collections of `nodes`, in their order; the others are left out, logged and reported (FeedItems).
  # Raises ArgumentError when the nodes are not a list.
  def self.usable(nodes)
    raise ArgumentError, "collections is not a list" unless nodes.is_a?(Array)

    FeedItems.usable("Shopify collections", nodes.map { |node| from_node(node) })
  end

  # The collection of one node, or the reason (a Symbol) it cannot be shown.
  def self.from_node(node)
    return :not_an_object unless node.is_a?(Hash)
    return :handle_missing unless text?(node["handle"])
    return :title_missing unless text?(node["title"])

    image_url = image_url_of(node)
    return :image_missing unless image_url

    new(title: node["title"], url: "#{STORE_COLLECTIONS_URL}#{node['handle']}", image_url: image_url)
  end

  def self.text?(value) = value.is_a?(String) && value.present?

  # The node's image URL when it is absolute (the page cannot draw a relative one), else nil.
  def self.image_url_of(node)
    image = node["image"]
    url = image["url"] if image.is_a?(Hash)
    url if text?(url) && URI.parse(url).absolute?
  rescue URI::InvalidURIError
    nil
  end
  private_class_method :text?, :image_url_of
end
