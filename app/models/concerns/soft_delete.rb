module SoftDelete
  extend ActiveSupport::Concern

  included do
    scope :not_deleted, -> { unscope(where: :is_deleted).where(is_deleted: false) }
  end

  # Soft delete
  def destroy
    run_callbacks(:destroy) do
      update!(is_deleted: true)
    end
  end

  def delete
    update!(is_deleted: true)
  end
end
