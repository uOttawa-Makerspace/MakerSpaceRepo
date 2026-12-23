# frozen_string_literal: true

resources :discount_codes, only: %i[new index create]
resources :coupon_codes, only: %i[index create destroy edit update]

resources :custom_webhooks, only: [] do
  collection do
    post :orders_paid
    post :orders_fulfilled
    post :orders_cancelled
  end
end

resources :videos, only: %i[index new create destroy]
resources :project_kits, only: %i[index new create destroy] do
  patch :mark_delivered
  collection { get :populate_kit_users }
end

resources :cc_moneys, path: "rewards", only: [:index] do
  collection do
    post :redeem
    get :link_cc_to_user
  end
end

# The page used to live under /cc_moneys: bookmarks and the claim links in mails already sent
# keep working and land on the same page under /rewards, query string included. Answered here rather than with
# `redirect`, whose log line shows the target unfiltered, claim token and all.
get "/cc_moneys(/*rest)",
    format: false,
    to:
      lambda { |env|
        request = ActionDispatch::Request.new(env)
        rest = request.path_parameters[:rest].to_s.split("/").map { |segment| ERB::Util.url_encode(segment) }
        target = ["#{request.base_url}#{request.script_name}/rewards", *rest].join("/")
        target = "#{target}?#{request.query_string}" unless request.query_string.empty?
        [301, { "location" => target, "content-type" => "text/html; charset=utf-8", "content-length" => "0" }, []]
      }

resources :carts, only: [:index]
resources :order_items, only: %i[create update destroy] do
  post :revoke
  get :order_item_modal
  get :approve_order_item_modal
  get :revoke_order_item_modal
end

resources :orders, only: %i[index create] do
  resource :cancellation, only: :create, module: :orders
end
