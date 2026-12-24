# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_24_100000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "citext"
  enable_extension "pg_catalog.plpgsql"
  enable_extension "pg_trgm"
  enable_extension "unaccent"

  execute <<~'SQL'
    DO $$
    BEGIN
      IF NOT EXISTS (SELECT FROM pg_ts_config WHERE cfgname = 'english_unaccent' AND cfgnamespace = 'public'::regnamespace) THEN
        CREATE TEXT SEARCH CONFIGURATION public.english_unaccent (PARSER = pg_catalog."default");
        ALTER TEXT SEARCH CONFIGURATION public.english_unaccent ADD MAPPING FOR asciihword, asciiword, hword_asciipart WITH pg_catalog.english_stem;
        ALTER TEXT SEARCH CONFIGURATION public.english_unaccent ADD MAPPING FOR email, file, float, host, hword_numpart, int, numhword, numword, sfloat, uint, url, url_path, version WITH pg_catalog.simple;
        ALTER TEXT SEARCH CONFIGURATION public.english_unaccent ADD MAPPING FOR hword, hword_part, word WITH public.unaccent, pg_catalog.english_stem;
      END IF;
    END
    $$;
  SQL

  execute <<~'SQL'
    DO $$
    BEGIN
      IF NOT EXISTS (SELECT FROM pg_ts_config WHERE cfgname = 'french_unaccent' AND cfgnamespace = 'public'::regnamespace) THEN
        CREATE TEXT SEARCH CONFIGURATION public.french_unaccent (PARSER = pg_catalog."default");
        ALTER TEXT SEARCH CONFIGURATION public.french_unaccent ADD MAPPING FOR asciihword, asciiword, hword_asciipart WITH pg_catalog.french_stem;
        ALTER TEXT SEARCH CONFIGURATION public.french_unaccent ADD MAPPING FOR email, file, float, host, hword_numpart, int, numhword, numword, sfloat, uint, url, url_path, version WITH pg_catalog.simple;
        ALTER TEXT SEARCH CONFIGURATION public.french_unaccent ADD MAPPING FOR hword, hword_part, word WITH public.unaccent, pg_catalog.french_stem;
      END IF;
    END
    $$;
  SQL

  create_table "action_text_rich_texts", force: :cascade do |t|
    t.text "body"
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.datetime "updated_at", null: false
    t.index ["record_type", "record_id", "name"], name: "index_action_text_rich_texts_uniqueness", unique: true
  end

  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", precision: nil, null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", precision: nil, null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "admin_changes", force: :cascade do |t|
    t.bigint "subject_id", null: false
    t.bigint "actor_id"
    t.string "action", null: false
    t.jsonb "details", default: {}, null: false
    t.datetime "occurred_at", null: false
    t.index ["actor_id", "occurred_at"], name: "index_admin_changes_on_actor_id_and_occurred_at"
    t.index ["occurred_at"], name: "index_admin_changes_on_occurred_at"
    t.index ["subject_id", "occurred_at"], name: "index_admin_changes_on_subject_id_and_occurred_at"
    t.check_constraint "action::text = ANY (ARRAY['role_changed'::character varying, 'spaces_changed'::character varying, 'account_deactivated'::character varying, 'account_reactivated'::character varying, 'account_locked'::character varying, 'account_unlocked'::character varying, 'account_deleted'::character varying, 'account_restored'::character varying, 'booking_access_approved'::character varying, 'booking_access_declined'::character varying, 'booking_access_revoked'::character varying, 'membership_granted'::character varying, 'membership_revoked'::character varying, 'certification_demoted'::character varying, 'certification_restored'::character varying, 'volunteer_hours_corrected'::character varying, 'flag_added'::character varying, 'flag_removed'::character varying]::text[])", name: "admin_changes_action_check"
    t.check_constraint "jsonb_typeof(details) = 'object'::text", name: "admin_changes_details_object_check"
  end

  create_table "announcement_dismisses", force: :cascade do |t|
    t.bigint "announcement_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["announcement_id"], name: "index_announcement_dismisses_on_announcement_id"
    t.index ["user_id", "announcement_id"], name: "index_announcement_dismisses_on_user_id_and_announcement_id", unique: true
    t.index ["user_id"], name: "index_announcement_dismisses_on_user_id"
  end

  create_table "announcements", id: :serial, force: :cascade do |t|
    t.boolean "active", default: true
    t.datetime "created_at", precision: nil, null: false
    t.text "description"
    t.text "description_fr"
    t.date "end_date"
    t.string "public_goal"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["user_id"], name: "index_announcements_on_user_id"
    t.check_constraint "public_goal::text = ANY (ARRAY['volunteer'::character varying, 'regular_user'::character varying, 'staff'::character varying, 'admin'::character varying, 'all'::character varying]::text[])", name: "announcements_public_goal_check"
  end

  create_table "answers", id: :serial, force: :cascade do |t|
    t.boolean "correct", default: false
    t.datetime "created_at", precision: nil, null: false
    t.integer "question_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["question_id"], name: "index_answers_on_question_id"
  end

  create_table "api_idempotency_keys", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "key", limit: 255, null: false
    t.string "request_digest", null: false
    t.integer "response_status", null: false
    t.jsonb "response_body", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id", "key"], name: "index_api_idempotency_keys_on_user_id_and_key", unique: true
  end

  create_table "api_refresh_tokens", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.datetime "family_expires_at", null: false
    t.uuid "family_id", null: false
    t.datetime "last_used_at"
    t.bigint "replaced_by_id"
    t.datetime "revoked_at"
    t.string "token_digest", null: false
    t.integer "token_version", default: 0, null: false
    t.string "user_agent"
    t.integer "user_id", null: false
    t.index ["family_id"], name: "index_api_refresh_tokens_on_family_id"
    t.index ["token_digest"], name: "index_api_refresh_tokens_on_token_digest", unique: true
    t.index ["user_id"], name: "index_api_refresh_tokens_on_user_id"
    t.check_constraint "expires_at <= family_expires_at", name: "api_refresh_tokens_expires_within_cap"
  end

  create_table "area_options", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "name"
    t.datetime "updated_at", precision: nil, null: false
  end

  create_table "booking_status_reconciliations", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "now_booking_status_id", null: false
    t.datetime "restored_at"
    t.bigint "sub_space_booking_id", null: false
    t.bigint "was_booking_status_id"
    t.index ["sub_space_booking_id"], name: "index_booking_status_reconciliations_on_sub_space_booking_id"
  end

  create_table "booking_statuses", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description"
    t.string "name", null: false
    t.datetime "updated_at", null: false
  end

  create_table "categories", id: :serial, force: :cascade do |t|
    t.integer "category_option_id"
    t.datetime "created_at", precision: nil, null: false
    t.string "name"
    t.integer "project_proposal_id"
    t.integer "repository_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["category_option_id"], name: "index_categories_on_category_option_id"
    t.index ["project_proposal_id"], name: "index_categories_on_project_proposal_id"
    t.index ["repository_id"], name: "index_categories_on_repository_id"
  end

  create_table "category_options", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "name"
    t.datetime "updated_at", precision: nil, null: false
  end

  create_table "cc_money_claim_email_resends", force: :cascade do |t|
    t.integer "admin_id", null: false
    t.integer "cc_money_id", null: false
    t.datetime "created_at", null: false
    t.string "email", null: false
    t.index ["admin_id"], name: "index_cc_money_claim_email_resends_on_admin_id"
    t.index ["cc_money_id"], name: "index_cc_money_claim_email_resends_on_cc_money_id"
  end

  create_table "cc_money_email_corrections", force: :cascade do |t|
    t.integer "cc_money_id", null: false
    t.integer "admin_id", null: false
    t.string "old_email"
    t.string "new_email", null: false
    t.datetime "created_at", null: false
    t.index ["admin_id"], name: "index_cc_money_email_corrections_on_admin_id"
    t.index ["cc_money_id"], name: "index_cc_money_email_corrections_on_cc_money_id"
  end

  create_table "cc_moneys", id: :serial, force: :cascade do |t|
    t.integer "cc"
    t.integer "claim_token_generation", default: 0, null: false
    t.datetime "created_at", precision: nil, null: false
    t.boolean "legacy_duplicate", default: false, null: false
    t.boolean "linked", default: true
    t.integer "order_id"
    t.integer "proficient_project_id"
    t.string "purchaser_email"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.integer "volunteer_task_id"
    t.index ["order_id"], name: "index_cc_moneys_on_order_id"
    t.index ["proficient_project_id"], name: "index_cc_moneys_on_proficient_project_id"
    t.index ["user_id", "volunteer_task_id"], name: "index_cc_moneys_on_user_and_task_award", unique: true, where: "((volunteer_task_id IS NOT NULL) AND (NOT legacy_duplicate))"
    t.index ["user_id"], name: "index_cc_moneys_on_user_id"
    t.index ["volunteer_task_id"], name: "index_cc_moneys_on_volunteer_task_id"
  end

  create_table "certifications", id: :serial, force: :cascade do |t|
    t.boolean "active", default: true
    t.datetime "created_at", precision: nil, null: false
    t.string "demotion_reason"
    t.bigint "demotion_staff_id"
    t.string "level", null: false
    t.integer "training_session_id"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.string "share_token"
    t.index ["demotion_staff_id"], name: "index_certifications_on_demotion_staff_id"
    t.index ["share_token"], name: "index_certifications_on_share_token", unique: true
    t.index ["training_session_id"], name: "index_certifications_on_training_session_id"
    t.index ["user_id"], name: "index_certifications_on_user_id"
    t.check_constraint "level::text = ANY (ARRAY['Beginner'::character varying, 'Intermediate'::character varying, 'Advanced'::character varying]::text[])", name: "certifications_level_check"
  end

  create_table "chat_messages", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "is_read", default: false
    t.bigint "job_order_id"
    t.text "message"
    t.bigint "sender_id"
    t.datetime "updated_at", null: false
    t.index ["job_order_id"], name: "index_chat_messages_on_job_order_id"
    t.index ["sender_id"], name: "index_chat_messages_on_sender_id"
  end

  create_table "comments", id: :serial, force: :cascade do |t|
    t.text "content"
    t.datetime "created_at", precision: nil, null: false
    t.integer "repository_id"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "upvote", default: 0
    t.integer "user_id"
    t.string "username"
    t.index ["repository_id"], name: "index_comments_on_repository_id"
    t.index ["user_id"], name: "index_comments_on_user_id"
  end

  create_table "contact_infos", force: :cascade do |t|
    t.string "address"
    t.datetime "created_at", null: false
    t.string "email"
    t.string "name"
    t.string "phone_number"
    t.boolean "show_hours"
    t.bigint "space_id"
    t.datetime "updated_at", null: false
    t.string "url"
    t.index ["space_id"], name: "index_contact_infos_on_space_id"
  end

  create_table "counter_recount_corrections", force: :cascade do |t|
    t.string "column_name", null: false
    t.datetime "created_at", null: false
    t.integer "new_value", null: false
    t.integer "old_value"
    t.bigint "row_id", null: false
    t.datetime "run_at", null: false
    t.string "table_name", null: false
    t.index ["table_name", "row_id"], name: "index_counter_recount_corrections_on_table_name_and_row_id"
    t.check_constraint "table_name::text = ANY (ARRAY['repositories'::character varying, 'comments'::character varying]::text[])", name: "counter_recount_corrections_table_name_check"
  end

  create_table "coupon_codes", force: :cascade do |t|
    t.integer "cc_cost", null: false
    t.string "code"
    t.datetime "created_at", null: false
    t.integer "dollar_cost"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["user_id"], name: "index_coupon_codes_on_user_id"
    t.check_constraint "cc_cost >= 0", name: "coupon_codes_cc_cost_non_negative"
  end

  create_table "course_names", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name"
    t.datetime "updated_at", null: false
  end

  create_table "design_day_schedules", force: :cascade do |t|
    t.bigint "design_day_id"
    t.time "end"
    t.integer "event_for"
    t.integer "ordering"
    t.time "start"
    t.string "title_en"
    t.string "title_fr"
    t.index ["design_day_id"], name: "index_design_day_schedules_on_design_day_id"
  end

  create_table "design_days", force: :cascade do |t|
    t.date "day"
    t.boolean "is_live"
    t.string "sheet_key"
    t.boolean "show_floorplans", default: true
    t.boolean "show_floorplans_day2", default: true
    t.index "(true)", name: "index_design_days_single_row", unique: true
  end

  create_table "drop_off_locations", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name"
    t.datetime "updated_at", null: false
  end

  create_table "equipment", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "name"
    t.integer "repository_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["repository_id"], name: "index_equipment_on_repository_id"
  end

  create_table "equipment_options", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "name"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["name"], name: "index_equipment_options_on_name", unique: true
  end

  create_table "event_assignments", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "event_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["event_id"], name: "index_event_assignments_on_event_id"
    t.index ["user_id"], name: "index_event_assignments_on_user_id"
  end

  create_table "events", force: :cascade do |t|
    t.bigint "course_name_id"
    t.datetime "created_at", null: false
    t.bigint "created_by_id"
    t.text "description"
    t.boolean "draft", default: true
    t.datetime "end_time"
    t.string "event_type"
    t.string "google_calendar_id"
    t.string "google_event_id"
    t.string "language"
    t.string "recurrence_rule"
    t.bigint "space_id"
    t.datetime "start_time"
    t.string "title"
    t.bigint "training_id"
    t.datetime "updated_at", null: false
    t.bigint "updated_by_id"
    t.index ["course_name_id"], name: "index_events_on_course_name_id"
    t.index ["created_by_id"], name: "index_events_on_created_by_id"
    t.index ["space_id", "draft"], name: "idx_events_on_space_and_draft"
    t.index ["space_id", "start_time", "end_time"], name: "idx_events_on_space_and_times"
    t.index ["training_id"], name: "index_events_on_training_id"
    t.index ["updated_by_id"], name: "index_events_on_updated_by_id"
    t.check_constraint "event_type::text = ANY (ARRAY['shift'::character varying, 'training'::character varying, 'meeting'::character varying, 'other'::character varying, 'unavailability'::character varying]::text[])", name: "events_event_type_check"
  end

  create_table "exam_questions", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "exam_id"
    t.integer "question_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["exam_id"], name: "index_exam_questions_on_exam_id"
    t.index ["question_id"], name: "index_exam_questions_on_question_id"
  end

  create_table "exam_responses", id: :serial, force: :cascade do |t|
    t.integer "answer_id"
    t.boolean "correct"
    t.datetime "created_at", precision: nil, null: false
    t.integer "exam_question_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["answer_id"], name: "index_exam_responses_on_answer_id"
    t.index ["exam_question_id"], name: "index_exam_responses_on_exam_question_id"
  end

  create_table "exams", id: :serial, force: :cascade do |t|
    t.string "category"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "expired_at", precision: nil
    t.integer "score"
    t.string "status", default: "not started"
    t.integer "training_session_id"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["training_session_id"], name: "index_exams_on_training_session_id"
    t.index ["user_id"], name: "index_exams_on_user_id"
    t.check_constraint "status::text = ANY (ARRAY['not started'::character varying, 'incomplete'::character varying, 'passed'::character varying, 'failed'::character varying]::text[])", name: "exams_status_check"
  end

  create_table "faqs", force: :cascade do |t|
    t.text "body_en"
    t.text "body_fr"
    t.datetime "created_at", null: false
    t.integer "order"
    t.string "title_en"
    t.string "title_fr"
    t.datetime "updated_at", null: false
  end

  create_table "google_calendar_channels", force: :cascade do |t|
    t.string "channel_id", null: false
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.string "resource_id", null: false
    t.string "sync_token"
    t.datetime "updated_at", null: false
    t.index ["channel_id"], name: "index_google_calendar_channels_on_channel_id", unique: true
  end

  create_table "google_calendar_pending_changes", force: :cascade do |t|
    t.string "action", null: false
    t.integer "attempts", default: 0, null: false
    t.string "calendar_id"
    t.datetime "created_at", null: false
    t.bigint "event_id"
    t.string "google_event_id"
    t.bigint "shadowing_hour_id"
    t.datetime "updated_at", null: false
    t.index ["action", "event_id", "google_event_id", "shadowing_hour_id"], name: "index_google_calendar_pending_changes_identity", unique: true, nulls_not_distinct: true
    t.check_constraint "action::text = 'shadow_push'::text AND shadowing_hour_id IS NOT NULL AND event_id IS NULL OR action::text <> 'shadow_push'::text AND shadowing_hour_id IS NULL AND event_id IS NOT NULL", name: "google_calendar_pending_changes_subject_check"
    t.check_constraint "action::text = ANY (ARRAY['push'::character varying, 'remove'::character varying, 'shadow_push'::character varying]::text[])", name: "google_calendar_pending_changes_action_check"
  end

  create_table "helps", force: :cascade do |t|
    t.string "app_version"
    t.datetime "created_at", null: false
    t.string "email"
    t.datetime "filed_at"
    t.datetime "filing_claimed_at"
    t.string "gh_issue_number"
    t.datetime "mailed_at"
    t.datetime "mailing_claimed_at"
    t.string "name"
    t.integer "resends", default: 0, null: false
    t.boolean "share_email"
    t.string "source"
    t.string "subject"
    t.string "type_of_request"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["user_id"], name: "index_helps_on_user_id"
    t.check_constraint "source::text = ANY (ARRAY['help_page'::character varying, 'app'::character varying]::text[])", name: "helps_source_check"
    t.check_constraint "type_of_request::text = ANY (ARRAY['General question'::character varying, 'Technical issue'::character varying, 'Feature request'::character varying, 'Other'::character varying]::text[])", name: "helps_type_of_request_check"
  end

  create_table "job_options", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description"
    t.text "description_fr"
    t.decimal "fee", precision: 10, scale: 2, null: false
    t.boolean "is_deleted", default: false, null: false
    t.boolean "is_job_wide", default: false, null: false
    t.string "name", null: false
    t.string "name_fr"
    t.boolean "need_files", default: false, null: false
    t.datetime "updated_at", null: false
  end

  create_table "job_options_types", id: false, force: :cascade do |t|
    t.bigint "job_option_id", null: false
    t.bigint "job_type_id", null: false
    t.index ["job_option_id"], name: "index_job_options_types_on_job_option_id"
    t.index ["job_type_id"], name: "index_job_options_types_on_job_type_id"
  end

  create_table "job_order_messages", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "message"
    t.text "name"
    t.datetime "updated_at", null: false
  end

  create_table "job_order_statuses", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_order_id"
    t.bigint "job_status_id"
    t.string "reason"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["job_order_id"], name: "index_job_order_statuses_on_job_order_id"
    t.index ["job_status_id"], name: "index_job_order_statuses_on_job_status_id"
    t.index ["user_id"], name: "index_job_order_statuses_on_user_id"
    t.check_constraint "reason::text = ANY (ARRAY['owner_change'::character varying, 'invoice_mismatch'::character varying]::text[])", name: "job_order_statuses_reason_check"
  end

  create_table "job_orders", force: :cascade do |t|
    t.bigint "assigned_staff_id"
    t.text "comments"
    t.datetime "created_at", null: false
    t.boolean "is_deleted", default: false
    t.bigint "job_order_quote_id"
    t.bigint "job_service_group_id"
    t.bigint "job_type_id"
    t.bigint "legacy_print_order_id"
    t.string "shopify_draft_order_fingerprint"
    t.string "shopify_draft_order_id"
    t.text "staff_comments"
    t.datetime "updated_at", null: false
    t.text "user_comments"
    t.bigint "user_id"
    t.index ["assigned_staff_id"], name: "index_job_orders_on_assigned_staff_id"
    t.index ["job_order_quote_id"], name: "index_job_orders_on_job_order_quote_id"
    t.index ["job_service_group_id"], name: "index_job_orders_on_job_service_group_id"
    t.index ["job_type_id"], name: "index_job_orders_on_job_type_id"
    t.index ["legacy_print_order_id"], name: "index_job_orders_on_legacy_print_order_id", unique: true
    t.index ["user_id"], name: "index_job_orders_on_user_id"
  end

  create_table "job_quote_line_items", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "description", null: false
    t.bigint "job_order_id", null: false
    t.decimal "price", precision: 10, scale: 2
    t.datetime "updated_at", null: false
    t.index ["job_order_id"], name: "index_job_quote_line_items_on_job_order_id"
  end

  create_table "job_orders_services", id: false, force: :cascade do |t|
    t.bigint "job_order_id", null: false
    t.bigint "job_service_id", null: false
    t.index ["job_order_id"], name: "index_job_orders_services_on_job_order_id"
    t.index ["job_service_id"], name: "index_job_orders_services_on_job_service_id"
  end

  create_table "job_service_groups", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description"
    t.text "description_fr"
    t.boolean "is_deleted", default: false, null: false
    t.bigint "job_type_id", null: false
    t.boolean "multiple", default: false
    t.string "name", null: false
    t.string "name_fr"
    t.integer "text_field", default: 0
    t.datetime "updated_at", null: false
    t.index ["job_type_id"], name: "index_job_service_groups_on_job_type_id"
    t.check_constraint "text_field = ANY (ARRAY[0, 1, 2])", name: "job_service_groups_text_field_check"
  end

  create_table "job_services", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description"
    t.text "description_fr"
    t.decimal "external_price", precision: 10, scale: 2
    t.decimal "internal_price", precision: 10, scale: 2
    t.boolean "is_deleted", default: false, null: false
    t.bigint "job_order_id"
    t.bigint "job_service_group_id", null: false
    t.string "name", null: false
    t.string "name_fr"
    t.boolean "required", default: false, null: false
    t.string "unit"
    t.datetime "updated_at", null: false
    t.boolean "user_created", default: false
    t.index ["job_order_id"], name: "index_job_services_on_job_order_id"
    t.index ["job_service_group_id"], name: "index_job_services_on_job_service_group_id"
  end

  create_table "job_statuses", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description"
    t.string "description_fr"
    t.string "name", null: false
    t.string "name_fr"
    t.datetime "updated_at", null: false
  end

  create_table "job_task_options", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_option_id", null: false
    t.bigint "job_task_id", null: false
    t.datetime "updated_at", null: false
    t.index ["job_option_id"], name: "index_job_task_options_on_job_option_id"
    t.index ["job_task_id"], name: "index_job_task_options_on_job_task_id"
  end

  create_table "job_task_quote_options", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_option_id", null: false
    t.bigint "job_task_quote_id", null: false
    t.decimal "price", precision: 10, scale: 2
    t.datetime "updated_at", null: false
    t.index ["job_option_id"], name: "index_job_task_quote_options_on_job_option_id"
    t.index ["job_task_quote_id", "job_option_id"], name: "index_job_task_quote_options_on_quote_and_option", unique: true
    t.index ["job_task_quote_id"], name: "index_job_task_quote_options_on_job_task_quote_id"
  end

  create_table "job_task_quote_repairs", primary_key: "job_task_quote_id", force: :cascade do |t|
    t.datetime "archived_at", default: -> { "now()" }, null: false
    t.decimal "new_service_price", precision: 10, scale: 2
    t.decimal "new_service_quantity", precision: 10, scale: 4
    t.decimal "old_service_price", precision: 10, scale: 2
    t.decimal "old_service_quantity", precision: 10, scale: 4
    t.jsonb "row_data", null: false
  end

  create_table "job_task_quotes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_task_id", null: false
    t.decimal "price", precision: 10, scale: 2, null: false
    t.decimal "service_price", precision: 10, scale: 2
    t.decimal "service_quantity", precision: 10, scale: 4, default: "1.0"
    t.datetime "updated_at", null: false
    t.index ["job_task_id"], name: "index_job_task_quotes_on_job_task_id"
  end

  create_table "job_task_restorations", primary_key: "job_task_id", id: :bigint, default: nil, force: :cascade do |t|
    t.datetime "archived_at", default: -> { "now()" }, null: false
    t.bigint "job_task_quote_id"
    t.jsonb "quote_row"
    t.jsonb "task_row", null: false
  end

  create_table "job_tasks", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_order_id", null: false
    t.bigint "job_service_id"
    t.bigint "job_type_id"
    t.string "title", default: ""
    t.datetime "updated_at", null: false
    t.index ["job_order_id"], name: "index_job_tasks_on_job_order_id"
    t.index ["job_service_id"], name: "index_job_tasks_on_job_service_id"
    t.index ["job_type_id"], name: "index_job_tasks_on_job_type_id"
  end

  create_table "job_type_extras", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "description"
    t.bigint "job_type_id"
    t.string "name"
    t.decimal "price", precision: 10, scale: 2
    t.datetime "updated_at", null: false
    t.index ["job_type_id"], name: "index_job_type_extras_on_job_type_id"
  end

  create_table "job_types", force: :cascade do |t|
    t.text "comments"
    t.text "comments_fr"
    t.datetime "created_at", null: false
    t.text "description"
    t.text "description_fr"
    t.text "file_description"
    t.string "file_label", default: "File"
    t.boolean "is_deleted", default: false, null: false
    t.boolean "multiple_files", default: false, null: false
    t.string "name", null: false
    t.string "name_fr"
    t.decimal "service_fee", precision: 10, scale: 2
    t.datetime "updated_at", null: false
  end

  create_table "key_certifications", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["user_id"], name: "index_key_certifications_on_user_id"
  end

  create_table "key_requests", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "denial_reason"
    t.string "emergency_contact"
    t.string "emergency_contact_phone_number"
    t.string "emergency_contact_relation"
    t.string "phone_number"
    t.string "question_1"
    t.string "question_10"
    t.string "question_11"
    t.string "question_12"
    t.string "question_13"
    t.string "question_14"
    t.string "question_2"
    t.string "question_3"
    t.string "question_4"
    t.string "question_5"
    t.string "question_6"
    t.string "question_7"
    t.string "question_8"
    t.string "question_9"
    t.boolean "read_agreement", default: false, null: false
    t.boolean "read_lab_rules", default: false, null: false
    t.boolean "read_policies", default: false, null: false
    t.bigint "space_id"
    t.integer "status"
    t.string "student_number"
    t.bigint "supervisor_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.integer "user_status"
    t.index ["space_id"], name: "index_key_requests_on_space_id"
    t.index ["supervisor_id"], name: "index_key_requests_on_supervisor_id"
    t.index ["user_id"], name: "index_key_requests_on_user_id"
    t.check_constraint "status = ANY (ARRAY[0, 1, 2, 3])", name: "key_requests_status_check"
    t.check_constraint "user_status = ANY (ARRAY[0, 1, 2])", name: "key_requests_user_status_check"
  end

  create_table "key_transactions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.decimal "deposit_amount", precision: 10, scale: 2
    t.date "deposit_return_date"
    t.bigint "key_id"
    t.date "return_date"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["key_id"], name: "index_key_transactions_on_key_id"
    t.index ["key_id"], name: "index_key_transactions_on_key_id_open", unique: true, where: "(return_date IS NULL)"
    t.index ["user_id"], name: "index_key_transactions_on_user_id"
  end

  create_table "keys", force: :cascade do |t|
    t.string "additional_info", default: ""
    t.datetime "created_at", null: false
    t.string "custom_keycode"
    t.integer "key_type", default: 0
    t.string "number"
    t.bigint "space_id"
    t.integer "status", default: 0
    t.bigint "supervisor_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["space_id"], name: "index_keys_on_space_id"
    t.index ["supervisor_id"], name: "index_keys_on_supervisor_id"
    t.index ["user_id"], name: "index_keys_on_user_id"
    t.check_constraint "key_type = ANY (ARRAY[0, 1, 2])", name: "keys_key_type_check"
    t.check_constraint "status = ANY (ARRAY[0, 1, 2, 3, 4, 5])", name: "keys_status_check"
  end

  create_table "lab_sessions", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "mac_address"
    t.datetime "sign_in_time", precision: nil
    t.datetime "sign_out_time", precision: nil
    t.integer "space_id"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["space_id"], name: "index_lab_sessions_on_space_id"
    t.index ["user_id", "id"], name: "index_lab_sessions_on_user_id_and_id"
    t.index ["user_id"], name: "index_lab_sessions_on_user_id"
  end

  create_table "kiosk_sign_events", force: :cascade do |t|
    t.bigint "actor_id", null: false
    t.bigint "visitor_id", null: false
    t.bigint "space_id", null: false
    t.string "action", null: false
    t.datetime "created_at", null: false
    t.index ["actor_id"], name: "index_kiosk_sign_events_on_actor_id"
    t.index ["created_at"], name: "index_kiosk_sign_events_on_created_at"
    t.index ["space_id"], name: "index_kiosk_sign_events_on_space_id"
    t.index ["visitor_id"], name: "index_kiosk_sign_events_on_visitor_id"
    t.check_constraint "action::text = ANY (ARRAY['sign_in'::character varying, 'sign_out'::character varying]::text[])", name: "kiosk_sign_events_action_check"
  end

  create_table "learning_module_tracks", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "learning_module_id"
    t.jsonb "scorm_state"
    t.string "status", default: "In progress"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["learning_module_id"], name: "index_learning_module_tracks_on_learning_module_id"
    t.index ["user_id", "learning_module_id"], name: "index_learning_module_tracks_on_user_and_learning_module", unique: true
    t.check_constraint "status::text = ANY (ARRAY['In progress'::character varying, 'Completed'::character varying]::text[])", name: "learning_module_tracks_status_check"
  end

  create_table "learning_module_tracks_merged", force: :cascade do |t|
    t.datetime "archived_at", default: -> { "now()" }, null: false
    t.jsonb "keeper_after", null: false
    t.jsonb "keeper_before", null: false
    t.bigint "keeper_id", null: false
    t.bigint "merged_id", null: false
    t.jsonb "row_data", null: false
    t.text "source", null: false
    t.index ["merged_id"], name: "index_learning_module_tracks_merged_on_merged_id", unique: true
  end

  create_table "learning_modules", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description"
    t.text "description_fr"
    t.string "level", default: "Beginner"
    t.integer "order"
    t.string "scorm_entry_point"
    t.string "scorm_prefix"
    t.integer "scorm_status", default: 0
    t.string "shortcut_name"
    t.string "subskill"
    t.string "title"
    t.string "title_fr"
    t.integer "training_id"
    t.datetime "updated_at", null: false
    t.datetime "scorm_status_changed_at"
    t.string "scorm_error"
    t.index ["shortcut_name"], name: "index_learning_modules_on_shortcut_name", unique: true
    t.index ["training_id"], name: "index_learning_modules_on_training_id"
    t.check_constraint "level::text = ANY (ARRAY['General'::character varying, 'Beginner'::character varying, 'Intermediate'::character varying, 'Advanced'::character varying]::text[])", name: "learning_modules_level_check"
    t.check_constraint "scorm_status = ANY (ARRAY[0, 1, 2, 3])", name: "learning_modules_scorm_status_check"
  end

  create_table "likes", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "repository_id"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["repository_id"], name: "index_likes_on_repository_id"
    t.index ["user_id"], name: "index_likes_on_user_id"
    t.index ["user_id", "repository_id"], name: "index_likes_on_user_id_and_repository_id", unique: true
  end

  create_table "locker_options", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name"
    t.datetime "updated_at", null: false
    t.string "value"
    t.index ["name"], name: "index_locker_options_on_name", unique: true
  end

  create_table "locker_payments", force: :cascade do |t|
    t.decimal "amount", precision: 10, scale: 2
    t.datetime "created_at", null: false
    t.string "currency"
    t.string "hold_reason"
    t.bigint "locker_rental_id", null: false
    t.decimal "order_total", precision: 10, scale: 2
    t.datetime "paid_at", null: false
    t.string "resolution_note"
    t.datetime "resolved_at"
    t.bigint "resolved_by_id"
    t.string "shopify_order_id", null: false
    t.string "status", null: false
    t.datetime "updated_at", null: false
    t.bigint "ledger_entry_id"
    t.datetime "reversed_at"
    t.string "shopify_draft_order_id"
    t.index ["ledger_entry_id"], name: "index_locker_payments_on_ledger_entry_id", unique: true
    t.index ["locker_rental_id"], name: "index_locker_payments_held_on_locker_rental_id", where: "((status)::text = 'held'::text)"
    t.index ["locker_rental_id"], name: "index_locker_payments_on_locker_rental_id"
    t.index ["resolved_by_id"], name: "index_locker_payments_on_resolved_by_id"
    t.index ["shopify_draft_order_id"], name: "index_locker_payments_on_shopify_draft_order_id"
    t.index ["shopify_order_id"], name: "index_locker_payments_on_shopify_order_id", unique: true
    t.check_constraint "(status::text = 'held'::text) = (resolved_at IS NULL)", name: "locker_payments_resolved_unless_held_check"
    t.check_constraint "hold_reason IS NULL OR (hold_reason::text = ANY (ARRAY['renter_ineligible'::character varying, 'rental_cancelled'::character varying, 'not_activatable'::character varying, 'already_paid'::character varying, 'checkout_void'::character varying]::text[]))", name: "locker_payments_hold_reason_check"
    t.check_constraint "status::text <> 'held'::text OR hold_reason IS NOT NULL", name: "locker_payments_held_has_reason_check"
    t.check_constraint "status::text = ANY (ARRAY['applied'::character varying, 'held'::character varying, 'refunded'::character varying, 'dismissed'::character varying]::text[])", name: "locker_payments_status_check"
  end

  create_table "locker_rentals", force: :cascade do |t|
    t.datetime "cancelled_at"
    t.boolean "contacted_for_clearance", default: false, null: false
    t.bigint "course_name_id"
    t.datetime "created_at", null: false
    t.bigint "decided_by_id"
    t.bigint "locker_id"
    t.string "notes"
    t.datetime "notified_of_cancellation_at"
    t.datetime "owned_until"
    t.datetime "paid_at"
    t.bigint "preferred_locker_id"
    t.bigint "rented_by_id"
    t.string "requested_as"
    t.string "section_name"
    t.datetime "sent_to_checkout_at"
    t.string "shopify_draft_order_id"
    t.string "staff_notes"
    t.string "state"
    t.string "team_name"
    t.datetime "updated_at", null: false
    t.index ["course_name_id"], name: "index_locker_rentals_on_course_name_id"
    t.index ["decided_by_id"], name: "index_locker_rentals_on_decided_by_id"
    t.index ["locker_id"], name: "index_locker_rentals_on_locker_id"
    t.index ["locker_id"], name: "index_locker_rentals_on_locker_id_reserved", unique: true, where: "((state)::text = ANY ((ARRAY['await_payment'::character varying, 'active'::character varying])::text[]))"
    t.index ["preferred_locker_id"], name: "index_locker_rentals_on_preferred_locker_id"
    t.index ["rented_by_id"], name: "index_locker_rentals_on_rented_by_id"
    t.check_constraint "requested_as::text = ANY (ARRAY['staff'::character varying, 'student'::character varying, 'general'::character varying]::text[])", name: "locker_rentals_requested_as_check"
    t.check_constraint "(state::text <> ALL (ARRAY['await_payment'::character varying, 'active'::character varying]::text[])) OR locker_id IS NOT NULL", name: "locker_rentals_reserved_has_locker_check"
    t.check_constraint "state::text = ANY (ARRAY['reviewing'::character varying, 'await_payment'::character varying, 'active'::character varying, 'cancelled'::character varying]::text[])", name: "locker_rentals_state_check"
  end

  create_table "locker_sizes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "shopify_gid"
    t.string "size"
    t.datetime "updated_at", null: false
  end

  create_table "lockers", force: :cascade do |t|
    t.string "audience", default: "general"
    t.boolean "available", default: true, null: false
    t.datetime "created_at", null: false
    t.bigint "locker_size_id"
    t.text "notes"
    t.string "specifier"
    t.boolean "staff_only"
    t.datetime "updated_at", null: false
    t.index ["locker_size_id"], name: "index_lockers_on_locker_size_id"
    t.index ["specifier"], name: "index_lockers_on_specifier"
    t.check_constraint "audience::text = ANY (ARRAY['general'::character varying, 'staff'::character varying, 'gng'::character varying]::text[])", name: "lockers_audience_check"
  end

  create_table "membership_duplicate_closures", force: :cascade do |t|
    t.datetime "closed_at", default: -> { "now()" }, null: false
    t.bigint "kept_membership_id", null: false
    t.bigint "membership_id", null: false
    t.datetime "marked_updated_at", null: false
    t.string "previous_status", null: false
    t.datetime "previous_updated_at", null: false
    t.datetime "restored_at"
    t.string "shopify_draft_order_id"
    t.index ["kept_membership_id"], name: "index_membership_duplicate_closures_on_kept_membership_id"
    t.index ["membership_id"], name: "index_membership_duplicate_closures_open", unique: true, where: "(restored_at IS NULL)"
  end

  create_table "membership_tiers", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "duration", null: false
    t.decimal "external_price", precision: 10, scale: 2, default: "0.0", null: false
    t.boolean "hidden", default: false, null: false
    t.decimal "internal_price", precision: 10, scale: 2, default: "0.0", null: false
    t.string "title_en", null: false
    t.string "title_fr", null: false
    t.datetime "updated_at", null: false
  end

  create_table "memberships", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "end_date"
    t.bigint "membership_tier_id"
    t.string "shopify_draft_order_id"
    t.datetime "start_date"
    t.string "status", default: "pending"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["membership_tier_id"], name: "index_memberships_on_membership_tier_id"
    t.index ["user_id", "membership_tier_id"], name: "index_memberships_on_pending_user_and_tier", unique: true, where: "((status)::text = 'pending'::text)"
    t.index ["user_id", "membership_tier_id", "end_date"], name: "index_memberships_on_paid_grant_user_tier_and_end", unique: true, where: "(((status)::text = 'paid'::text) AND (shopify_draft_order_id IS NULL))"
    t.index ["user_id"], name: "index_memberships_on_user_id"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'paid'::character varying, 'failed'::character varying, 'expired'::character varying, 'revoked'::character varying]::text[])", name: "memberships_status_check"
  end

  create_table "nullified_references", force: :cascade do |t|
    t.datetime "archived_at", default: -> { "now()" }, null: false
    t.text "column_name", null: false
    t.text "migration_version", null: false
    t.bigint "new_value"
    t.bigint "old_value"
    t.jsonb "row_data", null: false
    t.bigint "row_id"
    t.text "table_name", null: false
  end

  create_table "opening_hours", force: :cascade do |t|
    t.integer "closed_all_week", default: 0
    t.bigint "contact_info_id"
    t.datetime "created_at", null: false
    t.integer "friday_closed_all_day", default: 0
    t.time "friday_closing"
    t.time "friday_opening"
    t.integer "monday_closed_all_day", default: 0
    t.time "monday_closing"
    t.time "monday_opening"
    t.text "notes_en"
    t.text "notes_fr"
    t.integer "saturday_closed_all_day", default: 0
    t.time "saturday_closing"
    t.time "saturday_opening"
    t.integer "sunday_closed_all_day", default: 0
    t.time "sunday_closing"
    t.time "sunday_opening"
    t.string "target_en"
    t.string "target_fr"
    t.integer "thursday_closed_all_day", default: 0
    t.time "thursday_closing"
    t.time "thursday_opening"
    t.integer "tuesday_closed_all_day", default: 0
    t.time "tuesday_closing"
    t.time "tuesday_opening"
    t.datetime "updated_at", null: false
    t.integer "wednesday_closed_all_day", default: 0
    t.time "wednesday_closing"
    t.time "wednesday_opening"
    t.index ["contact_info_id"], name: "index_opening_hours_on_contact_info_id"
    t.check_constraint "closed_all_week = ANY (ARRAY[0, 1, 2])", name: "opening_hours_closed_all_week_check"
    t.check_constraint "friday_closed_all_day = ANY (ARRAY[0, 1, 2])", name: "opening_hours_friday_closed_all_day_check"
    t.check_constraint "monday_closed_all_day = ANY (ARRAY[0, 1, 2])", name: "opening_hours_monday_closed_all_day_check"
    t.check_constraint "saturday_closed_all_day = ANY (ARRAY[0, 1, 2])", name: "opening_hours_saturday_closed_all_day_check"
    t.check_constraint "sunday_closed_all_day = ANY (ARRAY[0, 1, 2])", name: "opening_hours_sunday_closed_all_day_check"
    t.check_constraint "thursday_closed_all_day = ANY (ARRAY[0, 1, 2])", name: "opening_hours_thursday_closed_all_day_check"
    t.check_constraint "tuesday_closed_all_day = ANY (ARRAY[0, 1, 2])", name: "opening_hours_tuesday_closed_all_day_check"
    t.check_constraint "wednesday_closed_all_day = ANY (ARRAY[0, 1, 2])", name: "opening_hours_wednesday_closed_all_day_check"
  end

  create_table "order_items", id: :serial, force: :cascade do |t|
    t.text "admin_comments", default: ""
    t.datetime "created_at", precision: nil, null: false
    t.integer "order_id"
    t.integer "proficient_project_id"
    t.integer "quantity"
    t.string "status", default: "In progress"
    t.decimal "total_price", precision: 12, scale: 3
    t.decimal "unit_price", precision: 12, scale: 3
    t.datetime "updated_at", precision: nil, null: false
    t.text "user_comments", default: ""
    t.check_constraint "status::text = ANY (ARRAY['In progress'::character varying, 'Waiting for approval'::character varying, 'Awarded'::character varying, 'Revoked'::character varying]::text[])", name: "order_items_status_check"
  end

  create_table "order_statuses", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "name"
    t.datetime "updated_at", precision: nil, null: false
  end

  create_table "orders", id: :serial, force: :cascade do |t|
    t.datetime "cancelled_at"
    t.integer "cancelled_by_id"
    t.datetime "created_at", precision: nil, null: false
    t.integer "order_status_id"
    t.string "status", default: "in_progress", null: false
    t.decimal "subtotal", precision: 12, scale: 3
    t.decimal "total", precision: 12, scale: 3
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["cancelled_by_id"], name: "index_orders_on_cancelled_by_id"
    t.index ["user_id"], name: "index_orders_on_user_id"
    t.check_constraint "status::text = ANY (ARRAY['in_progress'::character varying, 'completed'::character varying]::text[])", name: "orders_status_check"
  end

  create_table "payment_checkout_backfills", primary_key: "payment_checkout_id", id: :bigint, default: nil, force: :cascade do |t|
    t.bigint "locker_rental_id", null: false
    t.string "provider_id", null: false
    t.string "status", null: false
    t.datetime "filled_at", precision: nil, default: -> { "now()" }, null: false
  end

  create_table "payment_checkouts", force: :cascade do |t|
    t.string "reference_type", null: false
    t.bigint "reference_id", null: false
    t.date "term"
    t.string "provider", null: false
    t.string "provider_id"
    t.string "status", default: "open", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "cleanup_status"
    t.datetime "cleanup_queued_at"
    t.datetime "cleanup_attempted_at"
    t.index ["id"], name: "index_payment_checkouts_cleanup_pending", where: "((cleanup_status)::text = 'pending'::text)"
    t.index ["provider", "provider_id"], name: "index_payment_checkouts_on_provider_and_provider_id", unique: true
    t.index ["reference_type", "reference_id"], name: "index_payment_checkouts_on_reference"
    t.index ["reference_type", "reference_id"], name: "index_payment_checkouts_one_open_per_reference", unique: true, where: "((status)::text = 'open'::text)"
    t.check_constraint "cleanup_status IS NULL OR (cleanup_status::text = ANY (ARRAY['pending'::character varying, 'deleted'::character varying, 'gone'::character varying, 'paid'::character varying]::text[]))", name: "payment_checkouts_cleanup_status_check"
    t.check_constraint "cleanup_status IS NULL OR provider_id IS NOT NULL AND cleanup_queued_at IS NOT NULL AND (status::text = 'void'::text OR status::text = 'paid'::text AND cleanup_status::text = 'paid'::text)", name: "payment_checkouts_cleanup_subject_check"
    t.check_constraint "status::text <> 'paid'::text OR provider_id IS NOT NULL", name: "payment_checkouts_paid_has_provider_id_check"
    t.check_constraint "status::text = ANY (ARRAY['open'::character varying, 'paid'::character varying, 'void'::character varying]::text[])", name: "payment_checkouts_status_check"
  end

  create_table "payment_ledger_backfills", primary_key: "payment_ledger_entry_id", id: :bigint, default: nil, force: :cascade do |t|
    t.bigint "locker_payment_id", null: false
    t.string "kind", null: false
    t.datetime "filled_at", precision: nil, default: -> { "now()" }, null: false
  end

  create_table "payment_ledger_entries", force: :cascade do |t|
    t.string "provider", null: false
    t.string "provider_ref", null: false
    t.decimal "amount", precision: 10, scale: 2
    t.string "kind", null: false
    t.bigint "reversed_entry_id"
    t.virtual "reversed_entry_kind", type: :string, as: "\nCASE\n    WHEN (reversed_entry_id IS NOT NULL) THEN 'payment'::text\n    ELSE NULL::text\nEND", stored: true
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["id", "provider", "provider_ref", "kind"], name: "index_payment_ledger_entries_reversal_target", unique: true
    t.index ["provider", "provider_ref"], name: "index_payment_ledger_entries_one_payment_per_provider_ref", unique: true, where: "((kind)::text = 'payment'::text)"
    t.index ["reversed_entry_id"], name: "index_payment_ledger_entries_on_reversed_entry_id", unique: true
    t.check_constraint "(kind::text = 'reversal'::text) = (reversed_entry_id IS NOT NULL)", name: "payment_ledger_entries_reversal_has_entry_check"
    t.check_constraint "amount IS NULL OR amount >= 0::numeric", name: "payment_ledger_entries_amount_check"
    t.check_constraint "kind::text = ANY (ARRAY['payment'::character varying, 'reversal'::character varying]::text[])", name: "payment_ledger_entries_kind_check"
  end

  create_table "photos", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "height"
    t.string "image_content_type"
    t.string "image_file_name"
    t.integer "image_file_size"
    t.datetime "image_updated_at", precision: nil
    t.bigint "learning_module_id"
    t.integer "position", default: 0, null: false
    t.integer "proficient_project_id"
    t.integer "project_proposal_id"
    t.integer "repository_id"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "volunteer_task_id"
    t.integer "width"
    t.index ["learning_module_id"], name: "index_photos_on_learning_module_id"
    t.index ["proficient_project_id"], name: "index_photos_on_proficient_project_id"
    t.index ["project_proposal_id"], name: "index_photos_on_project_proposal_id"
    t.index ["repository_id"], name: "index_photos_on_repository_id"
    t.index ["volunteer_task_id"], name: "index_photos_on_volunteer_task_id"
  end

  create_table "pi_readers", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "pi_location"
    t.string "pi_mac_address"
    t.integer "space_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["space_id"], name: "index_pi_readers_on_space_id"
  end

  create_table "popular_hours", force: :cascade do |t|
    t.integer "count", default: 0
    t.datetime "created_at", null: false
    t.integer "day"
    t.integer "hour"
    t.float "mean", default: 0.0
    t.float "previous_mean", default: 0.0
    t.bigint "space_id"
    t.datetime "updated_at", null: false
    t.index ["space_id"], name: "index_popular_hours_on_space_id"
  end

  create_table "printer_issues", force: :cascade do |t|
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.string "description"
    t.bigint "printer_id", null: false
    t.bigint "reporter_id", null: false
    t.string "summary", null: false
    t.datetime "updated_at", null: false
    t.index ["printer_id"], name: "index_printer_issues_on_printer_id"
    t.index ["reporter_id"], name: "index_printer_issues_on_reporter_id"
  end

  create_table "printer_sessions", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.boolean "in_use", default: false
    t.integer "printer_id", null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["printer_id"], name: "index_printer_sessions_on_printer_id"
    t.index ["user_id"], name: "index_printer_sessions_on_user_id"
  end

  create_table "printer_types", force: :cascade do |t|
    t.boolean "available", default: true
    t.datetime "created_at", null: false
    t.string "name"
    t.string "short_form", default: ""
    t.datetime "updated_at", null: false
  end

  create_table "printers", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.boolean "maintenance", default: false
    t.string "number"
    t.bigint "printer_type_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["printer_type_id"], name: "index_printers_on_printer_type_id"
  end

  create_table "processed_orders", force: :cascade do |t|
    t.datetime "applied_at"
    t.integer "attempts", default: 0, null: false
    t.datetime "created_at", null: false
    t.string "last_error"
    t.datetime "leased_until"
    t.datetime "next_attempt_at", default: -> { "CURRENT_TIMESTAMP" }, null: false
    t.string "order_name"
    t.jsonb "payload", null: false
    t.string "provider", null: false
    t.string "provider_ref", null: false
    t.datetime "reported_at"
    t.string "status", default: "received", null: false
    t.string "topic", null: false
    t.datetime "updated_at", null: false
    t.index ["provider", "provider_ref"], name: "index_processed_orders_on_provider_and_provider_ref", unique: true
    t.index ["status", "next_attempt_at"], name: "index_processed_orders_on_status_and_next_attempt_at"
    t.check_constraint "status::text = ANY (ARRAY['received'::character varying, 'applied'::character varying, 'failed'::character varying]::text[])", name: "processed_orders_status_check"
  end

  create_table "proficient_project_sessions", force: :cascade do |t|
    t.bigint "certification_id"
    t.datetime "created_at", null: false
    t.string "level"
    t.bigint "proficient_project_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["certification_id"], name: "index_proficient_project_sessions_on_certification_id"
    t.index ["proficient_project_id"], name: "index_proficient_project_sessions_on_proficient_project_id"
    t.index ["user_id"], name: "index_proficient_project_sessions_on_user_id"
    t.check_constraint "level::text = ANY (ARRAY['Beginner'::character varying, 'Intermediate'::character varying, 'Advanced'::character varying]::text[])", name: "proficient_project_sessions_level_check"
  end

  create_table "proficient_projects", id: :serial, force: :cascade do |t|
    t.integer "cc", default: 0
    t.datetime "created_at", precision: nil, null: false
    t.text "description"
    t.text "description_fr"
    t.bigint "drop_off_location_id"
    t.boolean "has_project_kit"
    t.boolean "is_virtual", default: false
    t.string "level", default: "Beginner"
    t.string "title"
    t.string "title_fr"
    t.integer "training_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["drop_off_location_id"], name: "index_proficient_projects_on_drop_off_location_id"
    t.index ["training_id"], name: "index_proficient_projects_on_training_id"
    t.check_constraint "cc >= 0", name: "proficient_projects_cc_non_negative"
    t.check_constraint "level::text = ANY (ARRAY['General'::character varying, 'Beginner'::character varying, 'Intermediate'::character varying, 'Advanced'::character varying]::text[])", name: "proficient_projects_level_check"
  end

  create_table "programs", id: :serial, force: :cascade do |t|
    t.boolean "active", default: true
    t.datetime "created_at", precision: nil, null: false
    t.string "program_type"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["user_id", "program_type"], name: "index_programs_on_user_id_and_program_type", unique: true
    t.index ["user_id"], name: "index_programs_on_user_id"
    t.check_constraint "program_type::text = ANY (ARRAY['Volunteer Program'::character varying, 'Development Program'::character varying, 'Teams Program'::character varying]::text[])", name: "programs_program_type_check"
  end

  create_table "project_joins", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "project_proposal_id"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["project_proposal_id"], name: "index_project_joins_on_project_proposal_id"
    t.index ["user_id"], name: "index_project_joins_on_user_id"
  end

  create_table "project_kits", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "delivered", default: false
    t.bigint "learning_module_id"
    t.string "name"
    t.bigint "proficient_project_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["learning_module_id"], name: "index_project_kits_on_learning_module_id"
    t.index ["proficient_project_id"], name: "index_project_kits_on_proficient_project_id"
    t.index ["user_id"], name: "index_project_kits_on_user_id"
  end

  create_table "project_proposals", id: :serial, force: :cascade do |t|
    t.integer "admin_id"
    t.integer "approved"
    t.string "area", default: [], array: true
    t.string "client"
    t.string "client_background"
    t.string "client_interest"
    t.string "client_type"
    t.datetime "created_at", precision: nil, null: false
    t.text "description"
    t.string "email"
    t.text "equipments", default: "Not informed / Pas informé"
    t.bigint "linked_project_proposal_id"
    t.string "past_experiences"
    t.integer "project_cost"
    t.string "project_type"
    t.integer "prototype_cost"
    t.integer "season"
    t.string "slug"
    t.string "supervisor_background"
    t.string "title"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.string "username"
    t.integer "year"
    t.string "youtube_link"
    t.index ["admin_id"], name: "index_project_proposals_on_admin_id"
    t.index ["linked_project_proposal_id"], name: "index_project_proposals_on_linked_project_proposal_id"
    t.index ["title"], name: "index_project_proposals_on_title", opclass: :gin_trgm_ops, using: :gin
    t.index ["user_id"], name: "index_project_proposals_on_user_id"
    t.index ["year", "season"], name: "index_project_proposals_on_year_and_season"
    t.check_constraint "approved = ANY (ARRAY[0, 1])", name: "project_proposals_approved_check"
    t.check_constraint "client_type::text = ANY (ARRAY['Organization / Organisation'::character varying, 'Individual / Individuel'::character varying]::text[])", name: "project_proposals_client_type_check"
    t.check_constraint "project_type::text = ANY (ARRAY['General'::character varying, 'Spécifique au client / Client Specific'::character varying, 'N/A | S/O'::character varying]::text[])", name: "project_proposals_project_type_check"
    t.check_constraint "season = ANY (ARRAY[0, 1, 2])", name: "project_proposals_season_check"
  end

  create_table "project_requirements", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "proficient_project_id"
    t.integer "required_project_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["proficient_project_id"], name: "index_project_requirements_on_proficient_project_id"
    t.index ["required_project_id"], name: "index_project_requirements_on_required_project_id"
  end

  create_table "questions", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.text "description"
    t.text "description_fr"
    t.string "image_content_type"
    t.string "image_file_name"
    t.integer "image_file_size"
    t.datetime "image_updated_at", precision: nil
    t.string "level", default: "Beginner"
    t.integer "training_id"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["user_id"], name: "index_questions_on_user_id"
    t.check_constraint "level::text = ANY (ARRAY['Beginner'::character varying, 'Intermediate'::character varying, 'Advanced'::character varying]::text[])", name: "questions_level_check"
  end

  create_table "questions_trainings", id: false, force: :cascade do |t|
    t.bigint "question_id", null: false
    t.bigint "training_id", null: false
    t.index ["question_id"], name: "index_questions_trainings_on_question_id"
    t.index ["training_id"], name: "index_questions_trainings_on_training_id"
  end

  create_table "quick_access_links", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name"
    t.string "path"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id"], name: "index_quick_access_links_on_user_id"
  end

  create_table "rate_limit_counters", primary_key: "key", id: :string, force: :cascade do |t|
    t.integer "count", default: 0, null: false
    t.datetime "expires_at", null: false
    t.index ["expires_at"], name: "index_rate_limit_counters_on_expires_at"
  end

  create_table "recorded_errors", force: :cascade do |t|
    t.string "reference", null: false
    t.string "request_id", null: false
    t.string "error_class", null: false
    t.string "message", null: false
    t.string "source", null: false
    t.string "http_method", null: false
    t.string "path", null: false
    t.integer "user_id"
    t.boolean "handled", null: false
    t.datetime "occurred_at", null: false
    t.index ["occurred_at"], name: "index_recorded_errors_on_occurred_at"
    t.index ["reference"], name: "index_recorded_errors_on_reference"
    t.index ["user_id"], name: "index_recorded_errors_on_user_id"
  end

  create_table "recurrence_rule_rewrites", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "migration_version", null: false
    t.text "new_rule", null: false
    t.text "old_rule", null: false
    t.bigint "record_id", null: false
    t.string "table_name", null: false
    t.index ["table_name", "record_id", "migration_version"], name: "index_recurrence_rule_rewrites_once", unique: true
  end

  create_table "recurring_bookings", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "repo_files", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "file_content_type"
    t.string "file_file_name"
    t.integer "file_file_size"
    t.datetime "file_updated_at", precision: nil
    t.bigint "learning_module_id"
    t.integer "proficient_project_id"
    t.integer "project_proposal_id"
    t.integer "repository_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["learning_module_id"], name: "index_repo_files_on_learning_module_id"
    t.index ["proficient_project_id"], name: "index_repo_files_on_proficient_project_id"
    t.index ["project_proposal_id"], name: "index_repo_files_on_project_proposal_id"
    t.index ["repository_id"], name: "index_repo_files_on_repository_id"
  end

  create_table "repositories", id: :serial, force: :cascade do |t|
    t.string "category"
    t.datetime "created_at", precision: nil, null: false
    t.boolean "deleted"
    t.string "description"
    t.boolean "featured", default: false
    t.string "github"
    t.string "github_url"
    t.string "license"
    t.integer "like", default: 0
    t.integer "make", default: 0
    t.integer "make_id"
    t.string "password"
    t.integer "project_proposal_id"
    t.string "share_type"
    t.string "slug"
    t.string "title"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.string "youtube_link"
    t.integer "hidden_reason"
    t.virtual "search_vector", type: :tsvector, as: "(((setweight(to_tsvector('english_unaccent'::regconfig, (COALESCE(title, ''::character varying))::text), 'A'::\"char\") || setweight(to_tsvector('english_unaccent'::regconfig, (COALESCE(description, ''::character varying))::text), 'B'::\"char\")) || setweight(to_tsvector('french_unaccent'::regconfig, (COALESCE(title, ''::character varying))::text), 'A'::\"char\")) || setweight(to_tsvector('french_unaccent'::regconfig, (COALESCE(description, ''::character varying))::text), 'B'::\"char\"))", stored: true
    t.index ["category"], name: "index_repositories_on_category", opclass: :gin_trgm_ops, using: :gin
    t.index ["description"], name: "index_repositories_on_description", opclass: :gin_trgm_ops, using: :gin
    t.index ["make_id"], name: "index_repositories_on_make_id"
    t.index ["project_proposal_id"], name: "index_repositories_on_project_proposal_id"
    t.index ["search_vector"], name: "index_repositories_on_search_vector", using: :gin
    t.index ["title"], name: "index_repositories_on_title", opclass: :gin_trgm_ops, using: :gin
    t.index ["user_id", "title"], name: "index_repositories_on_user_id_and_title", unique: true
    t.index ["user_id"], name: "index_repositories_on_user_id"
    t.check_constraint "hidden_reason = ANY (ARRAY[0, 1, 2])", name: "repositories_hidden_reason_check"
    t.check_constraint "hidden_reason IS NULL OR deleted IS TRUE", name: "repositories_hidden_reason_only_when_hidden"
    t.check_constraint "share_type::text = ANY (ARRAY['public'::character varying, 'private'::character varying]::text[])", name: "repositories_share_type_check"
  end

  create_table "repositories_users", id: false, force: :cascade do |t|
    t.integer "repository_id", null: false
    t.integer "user_id", null: false
    t.index ["repository_id"], name: "index_repositories_users_on_repository_id"
    t.index ["user_id"], name: "index_repositories_users_on_user_id"
  end

  create_table "require_trainings", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "training_id"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "volunteer_task_id"
    t.index ["training_id"], name: "index_require_trainings_on_training_id"
    t.index ["volunteer_task_id"], name: "index_require_trainings_on_volunteer_task_id"
  end

  create_table "restored_rows", force: :cascade do |t|
    t.datetime "archived_at", default: -> { "now()" }, null: false
    t.integer "category_option_id"
    t.text "migration_version", null: false
    t.text "name"
    t.bigint "parent_id", null: false
    t.text "parent_type", null: false
    t.bigint "row_id", null: false
    t.datetime "row_updated_at"
    t.text "table_name", null: false
  end

  create_table "rfids", id: :serial, force: :cascade do |t|
    t.string "card_number", null: false
    t.datetime "created_at", precision: nil, null: false
    t.string "mac_address"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["card_number"], name: "index_rfids_on_card_number", unique: true
    t.index ["user_id"], name: "index_rfids_on_user_id"
    t.check_constraint "card_number IS NOT NULL AND card_number::text ~ '\\S'::text", name: "rfids_card_number_present_check"
  end

  create_table "settings", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.datetime "updated_at", null: false
    t.string "value"
    t.index ["key"], name: "index_settings_on_key", unique: true
  end

  create_table "shadowing_hours", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "end_time", precision: nil
    t.string "event_id"
    t.bigint "space_id"
    t.datetime "start_time", precision: nil
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["space_id"], name: "index_shadowing_hours_on_space_id"
    t.index ["user_id"], name: "index_shadowing_hours_on_user_id"
  end

  create_table "shifts", force: :cascade do |t|
    t.string "course"
    t.datetime "created_at", null: false
    t.datetime "end_datetime", precision: nil
    t.string "google_event_id"
    t.string "language"
    t.boolean "pending", default: true
    t.text "reason"
    t.bigint "space_id"
    t.datetime "start_datetime", precision: nil
    t.bigint "training_id"
    t.datetime "updated_at", null: false
    t.index ["space_id"], name: "index_shifts_on_space_id"
    t.index ["training_id"], name: "index_shifts_on_training_id"
  end

  create_table "shifts_users", id: false, force: :cascade do |t|
    t.bigint "shift_id", null: false
    t.bigint "user_id", null: false
    t.index ["shift_id"], name: "index_shifts_users_on_shift_id"
    t.index ["user_id"], name: "index_shifts_users_on_user_id"
  end

  create_table "skills", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "name"
    t.datetime "updated_at", null: false
  end

  create_table "space_manager_joins", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "space_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["space_id"], name: "index_space_manager_joins_on_space_id"
    t.index ["user_id"], name: "index_space_manager_joins_on_user_id"
  end

  create_table "spaces", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.integer "destroy_admin_id"
    t.string "keycode", default: ""
    t.integer "max_capacity"
    t.string "name"
    t.datetime "updated_at", precision: nil, null: false
    t.index "lower((name)::text)", name: "index_spaces_on_lower_name", unique: true
  end

  create_table "spaces_trainings", id: false, force: :cascade do |t|
    t.integer "space_id", null: false
    t.integer "training_id", null: false
    t.index ["space_id"], name: "index_spaces_trainings_on_space_id"
    t.index ["training_id"], name: "index_spaces_trainings_on_training_id"
  end

  create_table "staff_availabilities", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "day"
    t.datetime "end_datetime"
    t.time "end_time"
    t.boolean "recurring", default: true
    t.datetime "start_datetime"
    t.time "start_time"
    t.bigint "time_period_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["time_period_id"], name: "index_staff_availabilities_on_time_period_id"
    t.index ["user_id"], name: "index_staff_availabilities_on_user_id"
  end

  create_table "staff_availability_exceptions", force: :cascade do |t|
    t.integer "covers", default: 0
    t.bigint "staff_availability_id"
    t.datetime "start_at"
    t.index ["staff_availability_id"], name: "index_staff_availability_exceptions_on_staff_availability_id"
    t.check_constraint "covers = ANY (ARRAY[0, 1])", name: "staff_availability_exceptions_covers_check"
  end

  create_table "staff_external_unavailabilities", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "ics_url"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id"], name: "index_staff_external_unavailabilities_on_user_id"
  end

  create_table "staff_needed_calendars", force: :cascade do |t|
    t.string "calendar_url", null: false
    t.string "color"
    t.datetime "created_at", null: false
    t.string "name"
    t.string "role"
    t.bigint "space_id"
    t.datetime "updated_at", null: false
    t.index ["space_id"], name: "index_staff_needed_calendars_on_space_id"
    t.index ["space_id"], name: "index_unique_open_hours_per_space", unique: true, where: "((role)::text = 'open_hours'::text)"
    t.check_constraint "role::text = ANY (ARRAY[''::character varying, 'open_hours'::character varying]::text[])", name: "staff_needed_calendars_role_check"
  end

  create_table "staff_spaces", force: :cascade do |t|
    t.string "color"
    t.datetime "created_at", null: false
    t.bigint "space_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["space_id", "user_id"], name: "idx_staff_spaces_space_user"
    t.index ["user_id", "space_id"], name: "index_staff_spaces_on_user_id_and_space_id", unique: true
    t.index ["user_id"], name: "index_staff_spaces_on_user_id"
  end

  create_table "staff_unavailabilities", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description"
    t.datetime "end_time"
    t.string "recurrence_rule"
    t.datetime "start_time"
    t.string "title"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["user_id"], name: "index_staff_unavailabilities_on_user_id"
  end

  create_table "sub_space_booking_status_settlements", force: :cascade do |t|
    t.string "new_status", null: false
    t.string "old_status", null: false
    t.datetime "settled_at", null: false
    t.bigint "sub_space_booking_id", null: false
    t.index ["sub_space_booking_id"], name: "index_status_settlements_on_sub_space_booking_id"
  end

  create_table "sub_space_booking_statuses", force: :cascade do |t|
    t.bigint "booking_status_id"
    t.datetime "created_at", null: false
    t.bigint "sub_space_booking_id"
    t.datetime "updated_at", null: false
    t.index ["booking_status_id"], name: "index_sub_space_booking_statuses_on_booking_status_id"
    t.index ["sub_space_booking_id"], name: "index_sub_space_booking_statuses_on_sub_space_booking_id"
  end

  create_table "sub_space_bookings", force: :cascade do |t|
    t.datetime "approved_at"
    t.bigint "approved_by_id"
    t.boolean "blocking", default: false
    t.bigint "booking_status_id"
    t.datetime "created_at", null: false
    t.string "description"
    t.datetime "end_time", precision: nil
    t.string "google_booking_id"
    t.string "name"
    t.boolean "public", default: false
    t.bigint "recurring_booking_id"
    t.datetime "start_time", precision: nil
    t.string "status", default: "pending", null: false
    t.bigint "sub_space_booking_status_id"
    t.bigint "sub_space_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["approved_by_id"], name: "index_sub_space_bookings_on_approved_by_id"
    t.index ["booking_status_id"], name: "index_sub_space_bookings_on_booking_status_id"
    t.index ["google_booking_id"], name: "index_sub_space_bookings_on_google_booking_id", unique: true, where: "((google_booking_id IS NOT NULL) AND ((google_booking_id)::text <> ''::text))"
    t.index ["recurring_booking_id"], name: "index_sub_space_bookings_on_recurring_booking_id"
    t.index ["sub_space_booking_status_id"], name: "index_sub_space_bookings_on_sub_space_booking_status_id"
    t.index ["sub_space_id"], name: "index_sub_space_bookings_on_sub_space_id"
    t.index ["user_id"], name: "index_sub_space_bookings_on_user_id"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'approved'::character varying, 'declined'::character varying]::text[])", name: "sub_space_bookings_status_check"
  end

  create_table "sub_spaces", force: :cascade do |t|
    t.boolean "approval_required", default: false
    t.datetime "created_at", null: false
    t.boolean "default_public", default: false
    t.integer "max_automatic_approval_hour"
    t.integer "maximum_booking_duration"
    t.integer "maximum_booking_hours_per_week"
    t.string "name"
    t.bigint "space_id"
    t.datetime "updated_at", null: false
    t.index ["space_id"], name: "index_sub_spaces_on_space_id"
  end

  create_table "tap_box_logs", force: :cascade do |t|
    t.string "card_number"
    t.datetime "created_at", null: false
    t.json "details", default: {}
    t.string "event_type", null: false
    t.string "mac_address"
    t.text "message", null: false
    t.bigint "space_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["card_number"], name: "index_tap_box_logs_on_card_number"
    t.index ["created_at"], name: "index_tap_box_logs_on_created_at"
    t.index ["event_type"], name: "index_tap_box_logs_on_event_type"
    t.index ["space_id"], name: "index_tap_box_logs_on_space_id"
    t.index ["user_id"], name: "index_tap_box_logs_on_user_id"
  end

  create_table "team_memberships", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "role", default: 0
    t.bigint "team_id"
    t.datetime "updated_at", null: false
    t.bigint "user_id"
    t.index ["team_id"], name: "index_team_memberships_on_team_id"
    t.index ["team_id"], name: "index_team_memberships_on_team_id_captain", unique: true, where: "(role = 2)"
    t.index ["user_id"], name: "index_team_memberships_on_user_id"
    t.check_constraint "role = ANY (ARRAY[0, 1, 2])", name: "team_memberships_role_check"
  end

  create_table "teams", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name"
    t.datetime "updated_at", null: false
  end

  create_table "time_periods", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.date "end_date"
    t.string "name"
    t.date "start_date"
    t.datetime "updated_at", null: false
  end

  create_table "training_requirements", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "level"
    t.bigint "proficient_project_id"
    t.bigint "training_id"
    t.datetime "updated_at", null: false
    t.index ["proficient_project_id"], name: "index_training_requirements_on_proficient_project_id"
    t.index ["training_id"], name: "index_training_requirements_on_training_id"
    t.check_constraint "level::text = ANY (ARRAY['General'::character varying, 'Beginner'::character varying, 'Intermediate'::character varying, 'Advanced'::character varying]::text[])", name: "training_requirements_level_check"
  end

  create_table "training_sessions", id: :serial, force: :cascade do |t|
    t.string "course"
    t.bigint "course_name_id"
    t.datetime "created_at", precision: nil, null: false
    t.string "level", default: "Beginner"
    t.integer "space_id"
    t.integer "training_id"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["course_name_id"], name: "index_training_sessions_on_course_name_id"
    t.index ["space_id"], name: "index_training_sessions_on_space_id"
    t.index ["training_id"], name: "index_training_sessions_on_training_id"
    t.index ["user_id"], name: "index_training_sessions_on_user_id"
    t.check_constraint "level::text = ANY (ARRAY['Beginner'::character varying, 'Intermediate'::character varying, 'Advanced'::character varying]::text[])", name: "training_sessions_level_check"
  end

  create_table "training_sessions_users", id: false, force: :cascade do |t|
    t.integer "training_session_id"
    t.integer "user_id"
    t.index ["training_session_id"], name: "index_training_sessions_users_on_training_session_id"
    t.index ["user_id"], name: "index_training_sessions_users_on_user_id"
  end

  create_table "training_skill_list_changes", force: :cascade do |t|
    t.bigint "training_id", null: false
    t.string "column_name", null: false
    t.text "old_value", null: false
    t.text "new_value", null: false
    t.datetime "changed_at", default: -> { "now()" }, null: false
    t.datetime "restored_at"
    t.index ["training_id", "column_name"], name: "index_training_skill_list_changes_on_training_and_column"
  end

  create_table "trainings", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.string "description_en"
    t.string "description_fr"
    t.boolean "has_badge", default: true
    t.string "list_of_skills_en"
    t.string "list_of_skills_fr"
    t.string "name_en"
    t.string "name_fr"
    t.bigint "skill_id"
    t.integer "space_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["skill_id"], name: "index_trainings_on_skill_id"
    t.index ["space_id"], name: "index_trainings_on_space_id"
  end

  create_table "unhashed_password_replacements", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.datetime "replaced_at", null: false
    t.index ["user_id"], name: "index_unhashed_password_replacements_on_user_id"
  end

  create_table "uni_programs", id: false, force: :cascade do |t|
    t.boolean "active", default: true, null: false
    t.string "department", null: false
    t.string "faculty", null: false
    t.string "level", null: false
    t.string "program", null: false
    t.index ["program", "level", "faculty"], name: "index_uni_programs_on_program_level_faculty_active", unique: true, where: "active"
    t.index ["program"], name: "index_uni_programs_on_program"
  end

  create_table "uoeng_profiles", force: :cascade do |t|
    t.integer "user_id", null: false
    t.string "emplid"
    t.string "faculty_code"
    t.string "faculty"
    t.string "program_code"
    t.string "level"
    t.boolean "full_time"
    t.boolean "current_semester"
    t.datetime "checked_at", null: false
    t.string "source", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["user_id"], name: "index_uoeng_profiles_on_user_id", unique: true
    t.check_constraint "level::text = ANY (ARRAY['undergrad'::character varying, 'grad'::character varying]::text[])", name: "uoeng_profiles_level_known"
    t.check_constraint "source::text = ANY (ARRAY['student_number'::character varying, 'email'::character varying]::text[])", name: "uoeng_profiles_source_known"
  end

  create_table "upvotes", id: :serial, force: :cascade do |t|
    t.integer "comment_id"
    t.datetime "created_at", precision: nil, null: false
    t.boolean "downvote"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["comment_id"], name: "index_upvotes_on_comment_id"
    t.index ["user_id"], name: "index_upvotes_on_user_id"
    t.index ["user_id", "comment_id"], name: "index_upvotes_on_user_id_and_comment_id", unique: true
  end

  create_table "user_booking_approvals", force: :cascade do |t|
    t.boolean "approved"
    t.string "comments"
    t.datetime "created_at", null: false
    t.date "date"
    t.datetime "decided_at"
    t.bigint "decided_by_id"
    t.string "identity"
    t.text "reason"
    t.bigint "staff_id"
    t.string "status", default: "pending", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["decided_by_id"], name: "index_user_booking_approvals_on_decided_by_id"
    t.index ["staff_id"], name: "index_user_booking_approvals_on_staff_id"
    t.index ["status"], name: "index_user_booking_approvals_on_status"
    t.index ["user_id"], name: "index_user_booking_approvals_on_user_id"
    t.check_constraint "identity::text = ANY (ARRAY['JMTS'::character varying, 'Staff'::character varying, 'GNG'::character varying, 'Other'::character varying]::text[])", name: "user_booking_approvals_identity_check"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'approved'::character varying, 'declined'::character varying, 'revoked'::character varying]::text[])", name: "user_booking_approvals_status_check"
  end

  create_table "users", id: :serial, force: :cascade do |t|
    t.string "access_token"
    t.boolean "active", default: true
    t.integer "auth_attempts", default: 0
    t.string "avatar_content_type"
    t.string "avatar_file_name"
    t.integer "avatar_file_size"
    t.datetime "avatar_updated_at", precision: nil
    t.boolean "booking_approval", default: false
    t.boolean "confirmed", default: false
    t.datetime "created_at", precision: nil, null: false
    t.datetime "deactivated_at"
    t.boolean "deleted", default: false, null: false
    t.text "description"
    t.citext "email"
    t.string "faculty"
    t.string "flag_message", default: ""
    t.boolean "flagged"
    t.string "gender"
    t.string "how_heard_about_us"
    t.string "identity"
    t.datetime "last_seen_at", precision: nil
    t.datetime "last_signed_in_time", precision: nil
    t.string "locale"
    t.boolean "locked", default: false
    t.datetime "locked_until", precision: nil
    t.string "name", null: false
    t.string "password"
    t.string "program"
    t.boolean "read_and_accepted_waiver_form", default: false
    t.integer "reputation", default: 0
    t.string "role", default: "regular_user"
    t.bigint "space_id"
    t.string "student_id"
    t.boolean "terms_and_conditions"
    t.integer "token_version", default: 0, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.string "url"
    t.string "use"
    t.citext "username", null: false
    t.integer "wallet", default: 0
    t.string "year_of_study"
    t.string "year_of_study_entered"
    t.string "year_of_study_set_by", default: "entered", null: false
    t.date "year_of_study_set_on", default: -> { "((now() AT TIME ZONE 'America/New_York'::text))::date" }, null: false
    t.index "lower((email)::text)", name: "index_users_on_lowercase_email", unique: true
    t.index "lower((username)::text)", name: "index_users_on_lowercase_username", unique: true
    t.index ["name"], name: "index_users_on_name", opclass: :gin_trgm_ops, using: :gin
    t.index ["space_id"], name: "index_users_on_space_id"
    t.index ["username"], name: "index_users_on_username", opclass: :gin_trgm_ops, using: :gin
    t.check_constraint "locale::text = ANY (ARRAY['en'::character varying, 'fr'::character varying]::text[])", name: "users_locale_supported"
    t.check_constraint "name IS NOT NULL AND name::text ~ '\\S'::text", name: "users_name_present_check"
    t.check_constraint "role::text = ANY (ARRAY['regular_user'::character varying, 'admin'::character varying, 'staff'::character varying, 'volunteer'::character varying, ''::character varying]::text[])", name: "users_role_check"
    t.check_constraint "username IS NOT NULL AND username ~ '\\S'::citext", name: "users_username_present_check"
    t.check_constraint "year_of_study_set_by::text = ANY (ARRAY['entered'::character varying, 'backfill_last_run'::character varying, 'backfill_marked_inactive'::character varying]::text[])", name: "users_year_of_study_set_by_known"
  end

  create_table "videos", id: :serial, force: :cascade do |t|
    t.datetime "created_at", precision: nil, null: false
    t.bigint "learning_module_id"
    t.boolean "processed", default: false, null: false
    t.integer "proficient_project_id"
    t.datetime "updated_at", precision: nil, null: false
    t.index ["learning_module_id"], name: "index_videos_on_learning_module_id"
    t.index ["proficient_project_id"], name: "index_videos_on_proficient_project_id"
  end

  create_table "volunteer_hour_date_backfills", primary_key: "volunteer_hour_id", id: :integer, default: nil, force: :cascade do |t|
    t.datetime "filled_at", precision: nil, default: -> { "now()" }, null: false
    t.datetime "filled_value", precision: nil
  end

  create_table "volunteer_hours", id: :serial, force: :cascade do |t|
    t.boolean "approval"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "date_of_task", precision: nil
    t.decimal "total_time", precision: 9, scale: 2, default: "0.0"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id", null: false
    t.integer "volunteer_task_id", null: false
    t.index ["user_id", "volunteer_task_id", "date_of_task", "total_time"], name: "index_volunteer_hours_on_pending_submission", unique: true, where: "(approval IS NULL)"
    t.index ["user_id"], name: "index_volunteer_hours_on_user_id"
    t.index ["volunteer_task_id"], name: "index_volunteer_hours_on_volunteer_task_id"
  end

  add_check_constraint "volunteer_hours", "date_of_task IS NOT NULL", name: "volunteer_hours_date_of_task_present_check", validate: false

  create_table "volunteer_task_join_duplicate_endings", force: :cascade do |t|
    t.bigint "volunteer_task_join_id", null: false
    t.bigint "kept_join_id", null: false
    t.string "old_state", null: false
    t.boolean "old_active"
    t.datetime "old_state_changed_at"
    t.bigint "old_state_changed_by_id"
    t.datetime "old_updated_at", null: false
    t.string "new_state", null: false
    t.datetime "ended_at", default: -> { "now()" }, null: false
    t.datetime "restored_at"
    t.index ["volunteer_task_join_id"], name: "index_join_duplicate_endings_on_join_id"
  end

  create_table "volunteer_task_join_state_changes", force: :cascade do |t|
    t.bigint "volunteer_task_join_id", null: false
    t.string "old_state", null: false
    t.datetime "old_state_changed_at"
    t.string "new_state", null: false
    t.datetime "changed_at", default: -> { "now()" }, null: false
    t.datetime "restored_at"
    t.index ["volunteer_task_join_id"], name: "index_join_state_changes_on_join_id"
  end

  create_table "volunteer_task_joins", id: :serial, force: :cascade do |t|
    t.boolean "active", default: true
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.string "user_type", default: "Volunteer"
    t.integer "volunteer_task_id"
    t.string "state", default: "joined", null: false
    t.datetime "state_changed_at"
    t.bigint "state_changed_by_id"
    t.index ["state_changed_by_id"], name: "index_volunteer_task_joins_on_state_changed_by_id"
    t.index ["volunteer_task_id", "user_id"], name: "index_volunteer_task_joins_on_task_and_user_when_joined", unique: true, where: "((state)::text = 'joined'::text)"
    t.index ["user_id"], name: "index_volunteer_task_joins_on_user_id"
    t.index ["volunteer_task_id"], name: "index_volunteer_task_joins_on_volunteer_task_id"
    t.index ["volunteer_task_id", "state"], name: "index_volunteer_task_joins_on_volunteer_task_id_and_state"
    t.check_constraint "state::text = ANY (ARRAY['joined'::character varying, 'completed'::character varying, 'left'::character varying, 'removed'::character varying]::text[])", name: "volunteer_task_joins_state_check"
    t.check_constraint "user_type::text = ANY (ARRAY['Volunteer'::character varying, 'Staff'::character varying, 'Admin'::character varying, 'Regular_user'::character varying]::text[])", name: "volunteer_task_joins_user_type_check"
  end

  create_table "volunteer_task_requests", id: :serial, force: :cascade do |t|
    t.boolean "approval"
    t.datetime "created_at", precision: nil, null: false
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.integer "volunteer_task_id"
    t.index ["user_id"], name: "index_volunteer_task_requests_on_user_id"
    t.index ["volunteer_task_id"], name: "index_volunteer_task_requests_on_volunteer_task_id"
  end

  create_table "volunteer_tasks", id: :serial, force: :cascade do |t|
    t.string "category", default: "Other"
    t.integer "cc", default: 0
    t.datetime "created_at", precision: nil, null: false
    t.text "description", default: ""
    t.text "description_fr"
    t.decimal "hours", precision: 5, scale: 2, default: "0.0"
    t.integer "joins", default: 1
    t.integer "space_id"
    t.string "status", default: "open"
    t.string "title", default: ""
    t.string "title_fr"
    t.datetime "updated_at", precision: nil, null: false
    t.integer "user_id"
    t.index ["space_id"], name: "index_volunteer_tasks_on_space_id"
    t.index ["user_id"], name: "index_volunteer_tasks_on_user_id"
    t.check_constraint "status::text = ANY (ARRAY['open'::character varying, 'completed'::character varying]::text[])", name: "volunteer_tasks_status_check"
  end

  create_table "walk_in_safety_sheets", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "emergency_contact_name"
    t.string "emergency_contact_telephone"
    t.string "guardian_signature"
    t.string "guardian_telephone_at_home"
    t.string "guardian_telephone_at_work"
    t.boolean "is_minor"
    t.string "minor_participant_name"
    t.string "participant_signature"
    t.string "participant_telephone_at_home"
    t.bigint "space_id"
    t.string "supervisor_contacts"
    t.string "supervisor_names"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["space_id"], name: "index_walk_in_safety_sheets_on_space_id"
    t.index ["user_id", "space_id"], name: "index_walk_in_safety_sheets_on_user_id_and_space_id", unique: true
    t.index ["user_id"], name: "index_walk_in_safety_sheets_on_user_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "admin_changes", "users", column: "actor_id"
  add_foreign_key "admin_changes", "users", column: "subject_id"
  add_foreign_key "announcement_dismisses", "announcements"
  add_foreign_key "announcement_dismisses", "users"
  add_foreign_key "announcements", "users"
  add_foreign_key "answers", "questions"
  add_foreign_key "api_idempotency_keys", "users", on_delete: :cascade
  add_foreign_key "api_refresh_tokens", "users", on_delete: :cascade
  add_foreign_key "categories", "category_options"
  add_foreign_key "categories", "project_proposals"
  add_foreign_key "categories", "repositories"
  add_foreign_key "cc_money_claim_email_resends", "cc_moneys", on_delete: :restrict
  add_foreign_key "cc_money_claim_email_resends", "users", column: "admin_id", on_delete: :restrict
  add_foreign_key "cc_money_email_corrections", "cc_moneys", on_delete: :restrict
  add_foreign_key "cc_money_email_corrections", "users", column: "admin_id", on_delete: :restrict
  add_foreign_key "cc_moneys", "orders"
  add_foreign_key "cc_moneys", "proficient_projects"
  add_foreign_key "cc_moneys", "users"
  add_foreign_key "cc_moneys", "volunteer_tasks"
  add_foreign_key "certifications", "training_sessions"
  add_foreign_key "certifications", "users"
  add_foreign_key "certifications", "users", column: "demotion_staff_id"
  add_foreign_key "chat_messages", "job_orders"
  add_foreign_key "chat_messages", "users", column: "sender_id"
  add_foreign_key "comments", "repositories"
  add_foreign_key "comments", "users"
  add_foreign_key "contact_infos", "spaces"
  add_foreign_key "coupon_codes", "users"
  add_foreign_key "design_day_schedules", "design_days"
  add_foreign_key "equipment", "repositories"
  add_foreign_key "event_assignments", "events"
  add_foreign_key "event_assignments", "users"
  add_foreign_key "events", "course_names", on_delete: :nullify
  add_foreign_key "events", "spaces"
  add_foreign_key "events", "trainings", on_delete: :nullify
  add_foreign_key "events", "users", column: "created_by_id"
  add_foreign_key "events", "users", column: "updated_by_id"
  add_foreign_key "exam_questions", "exams"
  add_foreign_key "exam_questions", "questions", on_delete: :nullify
  add_foreign_key "exam_responses", "answers", on_delete: :nullify
  add_foreign_key "exam_responses", "exam_questions", on_delete: :nullify
  add_foreign_key "exams", "training_sessions"
  add_foreign_key "exams", "users"
  add_foreign_key "google_calendar_pending_changes", "shadowing_hours", on_delete: :cascade
  add_foreign_key "helps", "users", on_delete: :nullify
  add_foreign_key "job_options_types", "job_options"
  add_foreign_key "job_options_types", "job_types"
  add_foreign_key "job_order_statuses", "job_orders"
  add_foreign_key "job_order_statuses", "job_statuses"
  add_foreign_key "job_order_statuses", "users"
  add_foreign_key "job_orders", "job_service_groups"
  add_foreign_key "job_orders", "job_types"
  add_foreign_key "job_orders", "users"
  add_foreign_key "job_orders", "users", column: "assigned_staff_id"
  add_foreign_key "job_orders_services", "job_orders"
  add_foreign_key "job_orders_services", "job_services"
  add_foreign_key "job_quote_line_items", "job_orders"
  add_foreign_key "job_service_groups", "job_types"
  add_foreign_key "job_services", "job_orders"
  add_foreign_key "job_services", "job_service_groups"
  add_foreign_key "job_task_options", "job_options"
  add_foreign_key "job_task_options", "job_tasks"
  add_foreign_key "job_task_quote_options", "job_options"
  add_foreign_key "job_task_quote_options", "job_task_quotes"
  add_foreign_key "job_task_quotes", "job_tasks"
  add_foreign_key "job_tasks", "job_orders"
  add_foreign_key "job_tasks", "job_services"
  add_foreign_key "job_tasks", "job_types"
  add_foreign_key "job_type_extras", "job_types"
  add_foreign_key "key_certifications", "users"
  add_foreign_key "key_requests", "spaces", on_delete: :nullify
  add_foreign_key "key_requests", "users"
  add_foreign_key "key_requests", "users", column: "supervisor_id"
  add_foreign_key "key_transactions", "keys"
  add_foreign_key "key_transactions", "users"
  add_foreign_key "keys", "spaces", on_delete: :nullify
  add_foreign_key "keys", "users"
  add_foreign_key "keys", "users", column: "supervisor_id"
  add_foreign_key "lab_sessions", "spaces"
  add_foreign_key "lab_sessions", "users"
  add_foreign_key "kiosk_sign_events", "spaces"
  add_foreign_key "kiosk_sign_events", "users", column: "actor_id"
  add_foreign_key "kiosk_sign_events", "users", column: "visitor_id"
  add_foreign_key "learning_module_tracks", "learning_modules"
  add_foreign_key "learning_module_tracks", "users"
  add_foreign_key "learning_modules", "trainings"
  add_foreign_key "likes", "repositories"
  add_foreign_key "likes", "users"
  add_foreign_key "locker_payments", "locker_rentals"
  add_foreign_key "locker_payments", "payment_ledger_entries", column: "ledger_entry_id"
  add_foreign_key "locker_payments", "users", column: "resolved_by_id"
  add_foreign_key "locker_rentals", "course_names", on_delete: :nullify
  add_foreign_key "locker_rentals", "lockers"
  add_foreign_key "locker_rentals", "lockers", column: "preferred_locker_id"
  add_foreign_key "locker_rentals", "users", column: "decided_by_id"
  add_foreign_key "locker_rentals", "users", column: "rented_by_id"
  add_foreign_key "lockers", "locker_sizes"
  add_foreign_key "memberships", "membership_tiers"
  add_foreign_key "memberships", "users"
  add_foreign_key "opening_hours", "contact_infos"
  add_foreign_key "order_items", "orders"
  add_foreign_key "order_items", "proficient_projects"
  add_foreign_key "orders", "order_statuses"
  add_foreign_key "orders", "users"
  add_foreign_key "orders", "users", column: "cancelled_by_id"
  add_foreign_key "payment_ledger_entries", "payment_ledger_entries", column: ["reversed_entry_id", "provider", "provider_ref", "reversed_entry_kind"], primary_key: ["id", "provider", "provider_ref", "kind"], name: "fk_payment_ledger_entries_reversed_entry"
  add_foreign_key "photos", "learning_modules"
  add_foreign_key "photos", "proficient_projects"
  add_foreign_key "photos", "project_proposals"
  add_foreign_key "photos", "repositories"
  add_foreign_key "photos", "volunteer_tasks"
  add_foreign_key "pi_readers", "spaces"
  add_foreign_key "popular_hours", "spaces"
  add_foreign_key "printer_issues", "printers"
  add_foreign_key "printer_issues", "users", column: "reporter_id"
  add_foreign_key "printer_sessions", "printers"
  add_foreign_key "printer_sessions", "users"
  add_foreign_key "printers", "printer_types"
  add_foreign_key "proficient_project_sessions", "certifications"
  add_foreign_key "proficient_project_sessions", "proficient_projects"
  add_foreign_key "proficient_project_sessions", "users"
  add_foreign_key "proficient_projects", "drop_off_locations"
  add_foreign_key "proficient_projects", "trainings"
  add_foreign_key "programs", "users"
  add_foreign_key "project_joins", "project_proposals"
  add_foreign_key "project_joins", "users"
  add_foreign_key "project_kits", "learning_modules"
  add_foreign_key "project_kits", "proficient_projects"
  add_foreign_key "project_kits", "users"
  add_foreign_key "project_proposals", "project_proposals", column: "linked_project_proposal_id", on_delete: :nullify
  add_foreign_key "project_proposals", "users"
  add_foreign_key "project_proposals", "users", column: "admin_id"
  add_foreign_key "project_requirements", "proficient_projects"
  add_foreign_key "project_requirements", "proficient_projects", column: "required_project_id"
  add_foreign_key "questions", "users"
  add_foreign_key "questions_trainings", "questions"
  add_foreign_key "questions_trainings", "trainings"
  add_foreign_key "quick_access_links", "users"
  add_foreign_key "recorded_errors", "users", on_delete: :nullify
  add_foreign_key "repo_files", "learning_modules"
  add_foreign_key "repo_files", "proficient_projects"
  add_foreign_key "repo_files", "project_proposals"
  add_foreign_key "repo_files", "repositories"
  add_foreign_key "repositories", "project_proposals", on_delete: :nullify
  add_foreign_key "repositories", "repositories", column: "make_id", on_delete: :nullify
  add_foreign_key "repositories", "users"
  add_foreign_key "repositories_users", "repositories", validate: false
  add_foreign_key "repositories_users", "users"
  add_foreign_key "require_trainings", "trainings"
  add_foreign_key "require_trainings", "volunteer_tasks"
  add_foreign_key "rfids", "users"
  add_foreign_key "shadowing_hours", "spaces"
  add_foreign_key "shadowing_hours", "users"
  add_foreign_key "shifts", "spaces"
  add_foreign_key "shifts", "trainings"
  add_foreign_key "shifts_users", "shifts"
  add_foreign_key "shifts_users", "users"
  add_foreign_key "space_manager_joins", "spaces"
  add_foreign_key "space_manager_joins", "users"
  add_foreign_key "spaces_trainings", "spaces"
  add_foreign_key "spaces_trainings", "trainings"
  add_foreign_key "staff_availabilities", "time_periods"
  add_foreign_key "staff_availabilities", "users"
  add_foreign_key "staff_availability_exceptions", "staff_availabilities"
  add_foreign_key "staff_external_unavailabilities", "users"
  add_foreign_key "staff_needed_calendars", "spaces"
  add_foreign_key "staff_spaces", "spaces"
  add_foreign_key "staff_spaces", "users"
  add_foreign_key "staff_unavailabilities", "users"
  add_foreign_key "sub_space_booking_statuses", "booking_statuses"
  add_foreign_key "sub_space_booking_statuses", "sub_space_bookings", on_delete: :cascade
  add_foreign_key "sub_space_bookings", "booking_statuses"
  add_foreign_key "sub_space_bookings", "recurring_bookings"
  add_foreign_key "sub_space_bookings", "sub_space_booking_statuses"
  add_foreign_key "sub_space_bookings", "sub_spaces", on_delete: :restrict
  add_foreign_key "sub_space_bookings", "users"
  add_foreign_key "sub_space_bookings", "users", column: "approved_by_id"
  add_foreign_key "sub_spaces", "spaces"
  add_foreign_key "tap_box_logs", "spaces"
  add_foreign_key "tap_box_logs", "users"
  add_foreign_key "team_memberships", "teams"
  add_foreign_key "team_memberships", "users"
  add_foreign_key "training_requirements", "proficient_projects"
  add_foreign_key "training_requirements", "trainings"
  add_foreign_key "training_sessions", "course_names", on_delete: :nullify
  add_foreign_key "training_sessions", "spaces"
  add_foreign_key "training_sessions", "trainings"
  add_foreign_key "training_sessions", "users"
  add_foreign_key "training_sessions_users", "users"
  add_foreign_key "trainings", "skills"
  add_foreign_key "trainings", "spaces"
  add_foreign_key "uoeng_profiles", "users", on_delete: :cascade
  add_foreign_key "upvotes", "comments"
  add_foreign_key "upvotes", "users"
  add_foreign_key "user_booking_approvals", "users"
  add_foreign_key "user_booking_approvals", "users", column: "decided_by_id", on_delete: :nullify
  add_foreign_key "user_booking_approvals", "users", column: "staff_id"
  add_foreign_key "users", "spaces"
  add_foreign_key "videos", "learning_modules"
  add_foreign_key "videos", "proficient_projects"
  add_foreign_key "volunteer_hours", "users"
  add_foreign_key "volunteer_hours", "volunteer_tasks"
  add_foreign_key "volunteer_task_joins", "users"
  add_foreign_key "volunteer_task_joins", "users", column: "state_changed_by_id", on_delete: :nullify
  add_foreign_key "volunteer_task_joins", "volunteer_tasks"
  add_foreign_key "volunteer_task_requests", "users"
  add_foreign_key "volunteer_task_requests", "volunteer_tasks"
  add_foreign_key "volunteer_tasks", "spaces"
  add_foreign_key "volunteer_tasks", "users"
  add_foreign_key "walk_in_safety_sheets", "spaces"
  add_foreign_key "walk_in_safety_sheets", "users"

  create_view "reporting_user_years", sql_definition: <<-SQL
      SELECT users.id AS user_id,
          CASE
              WHEN ((moves.n = 0) OR (users.year_of_study_entered IS NULL) OR ((users.year_of_study_entered)::text = 'Alumni'::text)) THEN users.year_of_study_entered
              WHEN ((entered.year >= (1)::numeric) AND (entered.year <= (7)::numeric) AND ((entered.year + (moves.n)::numeric) <= (8)::numeric)) THEN (((entered.year + (moves.n)::numeric))::text)::character varying
              ELSE 'Alumni'::character varying
          END AS year_of_study,
      users.year_of_study_entered,
      users.year_of_study_set_on,
      users.year_of_study_set_by
     FROM (((users
       CROSS JOIN LATERAL ( SELECT ((users.created_at AT TIME ZONE 'UTC'::text) AT TIME ZONE 'America/New_York'::text) AS created,
              ((now() AT TIME ZONE 'America/New_York'::text))::date AS today) here)
       CROSS JOIN LATERAL ( SELECT
                  CASE
                      WHEN ((users.identity)::text = ANY (ARRAY[('grad'::character varying)::text, ('undergrad'::character varying)::text, ('international_grad'::character varying)::text, ('international_undergrad'::character varying)::text])) THEN GREATEST(0, ((((EXTRACT(year FROM here.today))::integer -
                      CASE
                          WHEN (EXTRACT(month FROM here.created) > EXTRACT(month FROM here.today)) THEN 1
                          ELSE 0
                      END) - GREATEST(((EXTRACT(year FROM users.year_of_study_set_on))::integer +
                      CASE
                          WHEN (EXTRACT(month FROM here.created) > EXTRACT(month FROM users.year_of_study_set_on)) THEN 0
                          ELSE 1
                      END), ((EXTRACT(year FROM here.created))::integer + 1))) + 1))
                      ELSE 0
                  END AS n) moves)
       CROSS JOIN LATERAL ( SELECT COALESCE(("substring"((users.year_of_study_entered)::text, '^[0-9]+'::text))::numeric, (0)::numeric) AS year) entered);
  SQL

  execute <<~'SQL'
    CREATE OR REPLACE FUNCTION public.payment_ledger_entries_append_only()
     RETURNS trigger
     LANGUAGE plpgsql
    AS $function$
    BEGIN
      RAISE EXCEPTION 'payment_ledger_entries is append-only: % refused', TG_OP;
    END;
    $function$
  SQL

  execute <<~'SQL'
    CREATE TRIGGER payment_ledger_entries_no_change BEFORE DELETE OR UPDATE ON public.payment_ledger_entries FOR EACH ROW EXECUTE FUNCTION payment_ledger_entries_append_only()
  SQL

  execute <<~'SQL'
    CREATE TRIGGER payment_ledger_entries_no_truncate BEFORE TRUNCATE ON public.payment_ledger_entries FOR EACH STATEMENT EXECUTE FUNCTION payment_ledger_entries_append_only()
  SQL
end
