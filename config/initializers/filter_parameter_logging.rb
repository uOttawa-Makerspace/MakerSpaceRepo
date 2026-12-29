# Be sure to restart your server when you modify this file.

# Configure parameters to be filtered from the log file. Use this to limit dissemination of
# sensitive information. See the ActiveSupport::ParameterFilter documentation for supported
# notations and behaviors. Active Record takes the same list, so records that are inspected and the values in
# logged queries are filtered too.
require Rails.root.join("lib/filtered_names")

Rails.application.config.filter_parameters += FilteredNames::ALL
