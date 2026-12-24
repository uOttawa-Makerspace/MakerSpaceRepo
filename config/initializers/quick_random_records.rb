# frozen_string_literal: true

# The gem adds ActiveRecord::Base.random_records, and requiring it loads Active Record. Active Record copies settings
# such as the filtered values once, when it loads, so it must not load before the application is configured.
ActiveSupport.on_load(:active_record) { require "quick_random_records" }
