# frozen_string_literal: true

require "rails_helper"

# The cart, its flash messages and the read-only list of an order that was just checked out read their wording
# from the locale files, in the reader's language.
RSpec.describe "Cart pages by language", type: :request,
  mutant_expression: ["CartsController*", "OrderItemsController*"] do
  include ContentSpecHelpers

  let!(:member) { content_login!(create(:user, :regular_user)) }
  let(:project) { create(:proficient_project, title: "Lampe", title_fr: "Lampe", cc: 10) }

  def main = Nokogiri::HTML(response.body).at_css("main")

  def text = main.text.squish

  def add_to_cart(locale)
    post order_items_path(locale: locale), params: { order_item: { proficient_project_id: project.id, quantity: 2 } }
    flash[:notice]
  end

  def item = OrderItem.find_by!(proficient_project: project)

  def show_cart(locale)
    get carts_path, params: { locale: locale }
    text
  end

  # The order was paid in another tab between loading the cart and changing it.
  def pay_in_another_tab
    order = item.order
    order.update_columns(status: "completed", subtotal: 20.5)
    item.update_columns(total_price: 20.5)
    allow_any_instance_of(OrderItemsController).to receive(:current_order).and_return(Order.find(order.id))
  end

  def change_checked_out_item(locale)
    pay_in_another_tab
    patch order_item_path(item, locale: locale), params: { order_item: { quantity: 3 } }, xhr: true,
                                                 headers: { "Accept" => "text/javascript" }
    expect(response).to have_http_status(:conflict)
    response.body.squish # French puts a no-break space before a colon
  end

  it "keeps the English wording, empty and filled" do
    expect(show_cart(:en)).to include("Cart Summary", "There are no items in your shopping cart.",
                                      "Please check our proficient projects and add some items to your cart.")
    expect(add_to_cart(:en)).to eq("Successfully added item to cart")
    expect(show_cart(:en)).to include("Product", "Quantity", "Unit Price", "Sub Total", "Remove",
                                      "Proficient Project: Lampe",
                                      "Order summary", "Order Subtotal", "Total", "Confirm order")
    expect(change_checked_out_item(:en)).to include("This order was checked out with:", "(20.5 CC)",
                                                    "Total charged: 20.5 CC", "View your orders")
  end

  it "keeps the English wording of an item that can no longer be bought, and of its removal" do
    add_to_cart(:en)
    item.update_columns(quantity: 0)

    expect(show_cart(:en)).to include("No longer available: please remove this item",
                                      "Remove the items marked as no longer available to see your total and check out.")
    delete order_item_path(item, locale: :en)
    expect(flash[:notice]).to eq("Successfully removed item from cart")
  end

  it "shows the empty and the filled cart in French" do
    expect(show_cart(:fr)).to include("Sommaire du panier", "Votre panier est vide.",
                                      "Consultez nos projets de compétence et ajoutez des articles à votre panier.")
    expect(add_to_cart(:fr)).to eq("L'article a été ajouté à votre panier.")

    page = show_cart(:fr)
    expect(page).to include("Produit", "Quantité", "Prix unitaire", "Sous-total", "Retirer",
                            "Projet de compétence : Lampe",
                            "Sommaire de la commande", "Sous-total de la commande", "Total", "Confirmer la commande")
    %w[Cart Summary Product Quantity Price Remove Proficient Order Subtotal Confirm].each do |word|
      expect(page).not_to match(/\b#{word}\b/)
    end
    confirm = main.at_css("button[data-confirmation-message-value]")
    expect([confirm["aria-label"], confirm["data-confirmation-message-value"]])
      .to eq(["Confirmer la commande, le total est de 20 CC", "Passer cette commande?"])
  end

  it "asks in French to remove an item that can no longer be bought, and says it was removed" do
    add_to_cart(:fr)
    item.update_columns(quantity: 0)

    expect(show_cart(:fr)).to include("Plus disponible : veuillez retirer cet article",
                                      "Retirez les articles marqués comme non disponibles " \
                                      "pour voir votre total et passer la commande.")
    delete order_item_path(item, locale: :fr)
    expect(flash[:notice]).to eq("L'article a été retiré du panier.")
  end

  it "lists an order that was just checked out in French, with French amounts" do
    add_to_cart(:fr)

    body = change_checked_out_item(:fr)

    expect(body).to include("Voici le contenu de cette commande :", "(20,5 CC)",
                    "Total débité : 20,5 CC", "Voir vos commandes")
    expect(body).not_to include("checked out", "Total charged", "View your orders")
  end
end
