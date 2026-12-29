class Equipment < ApplicationRecord
  include ProjectLabel

  belongs_to :repository, -> { including_hidden }, optional: true
end
