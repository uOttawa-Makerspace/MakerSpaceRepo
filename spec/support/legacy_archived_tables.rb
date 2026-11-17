# frozen_string_literal: true

# The legacy tables that 20261116200000_archive_unused_legacy_tables moved into the `archive` schema, as db/schema.rb
# defined them before the move: the tables, their foreign keys and cc_moneys.discount_code_id. The specs of the
# migrations that read or moved those tables build them in public first. Schema changes are transactional in
# PostgreSQL, so each example's rollback removes them again.
module LegacyArchivedTables
  FOREIGN_KEYS = [
    %w[cc_moneys discount_codes],
    %w[discount_codes price_rules],
    %w[discount_codes users],
    %w[job_order_options job_options],
    %w[job_order_options job_orders],
    %w[job_order_quote_options job_options],
    %w[job_order_quote_options job_order_quotes],
    %w[job_order_quote_services job_order_quotes],
    %w[job_order_quote_services job_services],
    %w[job_order_quote_type_extras job_order_quotes],
    %w[job_order_quote_type_extras job_type_extras],
    %w[job_orders job_order_quotes],
    %w[proficient_projects_users proficient_projects],
    %w[proficient_projects_users users]
  ].freeze

  def create_legacy_archived_tables!
    connection = ActiveRecord::Base.connection
    create_legacy_tables(connection)
    connection.add_column :cc_moneys, :discount_code_id, :integer
    connection.add_index :cc_moneys, :discount_code_id
    FOREIGN_KEYS.each { |from, to| connection.add_foreign_key from, to }
    CcMoney.reset_column_information
  end

  private

  def create_legacy_tables(connection)
    connection.create_table "price_rules", id: :serial do |t|
      t.integer "cc"
      t.datetime "created_at", precision: nil, null: false
      t.datetime "expired_at", precision: nil
      t.string "shopify_price_rule_id"
      t.string "title"
      t.datetime "updated_at", precision: nil, null: false
      t.integer "usage_limit"
      t.integer "value"
    end

    connection.create_table "discount_codes", id: :serial do |t|
      t.string "code"
      t.datetime "created_at", precision: nil, null: false
      t.integer "price_rule_id"
      t.string "shopify_discount_code_id"
      t.datetime "updated_at", precision: nil, null: false
      t.integer "usage_count"
      t.integer "user_id"
      t.index ["price_rule_id"], name: "index_discount_codes_on_price_rule_id"
      t.index ["user_id"], name: "index_discount_codes_on_user_id"
    end

    connection.create_table "friendly_id_slugs", id: :serial do |t|
      t.datetime "created_at", precision: nil
      t.string "scope"
      t.string "slug", null: false
      t.integer "sluggable_id", null: false
      t.string "sluggable_type", limit: 50
      t.index ["slug", "sluggable_type", "scope"], name: "index_friendly_id_slugs_on_slug_and_sluggable_type_and_scope", unique: true
      t.index ["slug", "sluggable_type"], name: "index_friendly_id_slugs_on_slug_and_sluggable_type"
      t.index ["sluggable_id"], name: "index_friendly_id_slugs_on_sluggable_id"
      t.index ["sluggable_type"], name: "index_friendly_id_slugs_on_sluggable_type"
    end

    connection.create_table "proficient_projects_users", id: false do |t|
      t.integer "proficient_project_id", null: false
      t.integer "user_id", null: false
      t.index ["proficient_project_id"], name: "index_proficient_projects_users_on_proficient_project_id"
      t.index ["user_id"], name: "index_proficient_projects_users_on_user_id"
    end

    connection.create_table "job_order_quotes" do |t|
      t.datetime "created_at", null: false
      t.decimal "service_fee", precision: 10, scale: 2, null: false
      t.string "stripe_transaction_id"
      t.datetime "updated_at", null: false
    end

    connection.create_table "job_order_quote_services" do |t|
      t.datetime "created_at", null: false
      t.bigint "job_order_quote_id"
      t.bigint "job_service_id", null: false
      t.decimal "per_unit", precision: 10, scale: 2, null: false
      t.decimal "quantity", precision: 10, scale: 2, null: false
      t.datetime "updated_at", null: false
      t.index ["job_order_quote_id"], name: "index_job_order_quote_services_on_job_order_quote_id"
      t.index ["job_service_id"], name: "index_job_order_quote_services_on_job_service_id"
    end

    connection.create_table "job_order_quote_options" do |t|
      t.integer "amount", null: false
      t.datetime "created_at", null: false
      t.bigint "job_option_id", null: false
      t.bigint "job_order_quote_id"
      t.datetime "updated_at", null: false
      t.index ["job_option_id"], name: "index_job_order_quote_options_on_job_option_id"
      t.index ["job_order_quote_id"], name: "index_job_order_quote_options_on_job_order_quote_id"
    end

    connection.create_table "job_order_quote_type_extras" do |t|
      t.datetime "created_at", null: false
      t.bigint "job_order_quote_id"
      t.bigint "job_type_extra_id"
      t.decimal "price", precision: 10, scale: 2
      t.datetime "updated_at", null: false
      t.index ["job_order_quote_id"], name: "index_job_order_quote_type_extras_on_job_order_quote_id"
      t.index ["job_type_extra_id"], name: "index_job_order_quote_type_extras_on_job_type_extra_id"
    end

    connection.create_table "job_order_options" do |t|
      t.datetime "created_at", null: false
      t.bigint "job_option_id", null: false
      t.bigint "job_order_id", null: false
      t.datetime "updated_at", null: false
      t.index ["job_option_id"], name: "index_job_order_options_on_job_option_id"
      t.index ["job_order_id"], name: "index_job_order_options_on_job_order_id"
    end

    connection.create_table "print_orders", id: :serial do |t|
      t.boolean "approved"
      t.boolean "clean_part"
      t.text "comments"
      t.string "comments_box"
      t.string "comments_for_staff"
      t.datetime "created_at", precision: nil, null: false
      t.boolean "expedited"
      t.string "file_content_type"
      t.string "file_file_name"
      t.integer "file_file_size"
      t.datetime "file_updated_at", precision: nil
      t.string "final_file_content_type"
      t.string "final_file_file_name"
      t.integer "final_file_file_size"
      t.datetime "final_file_updated_at", precision: nil
      t.float "grams"
      t.float "grams_carbonfiber", default: 0.0
      t.float "grams_fiberglass", default: 0.0
      t.float "hours"
      t.text "material"
      t.float "material_cost"
      t.integer "order_type", default: 0
      t.boolean "payed"
      t.boolean "picked_up"
      t.float "price_per_gram"
      t.float "price_per_gram_carbonfiber", default: 0.0
      t.float "price_per_gram_fiberglass", default: 0.0
      t.float "price_per_hour"
      t.boolean "printed"
      t.float "quote"
      t.float "service_charge"
      t.boolean "sst"
      t.text "staff_comments"
      t.integer "staff_id"
      t.datetime "timestamp_approved", precision: nil
      t.datetime "timestamp_printed", precision: nil
      t.datetime "updated_at", precision: nil, null: false
      t.boolean "user_approval"
      t.integer "user_id"
    end
  end
end
