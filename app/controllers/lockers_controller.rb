class LockersController < AdminAreaController
  # Guests are sent to the login page before the admin check can send them away.
  prepend_before_action :signed_in
  before_action :locker_queries, only: %i[show update]

  def index
    load_index_page
  end

  def show
    @locker = Locker.find(params[:id])
    @active_locker_rental = @locker.locker_rentals.active.first
  end

  # Make a range of lockers
  # Maybe later this can be modified to take explicit non-numeric names
  def create
    @locker = Locker.new(locker_params)

    if @locker.save
      flash[:notice] = t('lockers.flash.created', specifier: @locker.specifier)
      redirect_to @locker
    else
      flash.now[:alert] = validation_message(@locker, "errors.lockers.locker_not_saved")
      load_index_page
      render :index, status: :unprocessable_entity
    end
  end

  # Custom route to create a range of lockers at once
  def create_multiple
    numbers = locker_number_range
    if numbers.nil?
      flash[:alert] = I18n.t('errors.lockers.range_invalid')
      redirect_to lockers_path(anchor: 'lockerInventory')
      return
    end

    @lockers =
      Locker.create(
        numbers.map do |specifier|
          {
            specifier: specifier,
            locker_size_id: locker_range_create_params[:locker_size_id]
          }
        end
      )
    unsaved = @lockers.reject(&:persisted?)
    if unsaved.empty?
      flash[:notice] = t('lockers.flash.range_created')
    else
      flash[:alert] = I18n.t('errors.lockers.range_not_created', refusals: refusals_of(unsaved))
    end
    redirect_to lockers_path(anchor: 'lockerInventory')
  end

  def update
    @locker = Locker.find(params[:id])
    if @locker.update(locker_params)
      respond_to do |format|
        format.html do
          flash[:notice] = t('lockers.flash.updated')
          redirect_to @locker
        end
        format.json { head :no_content }
      end
    else
      message = validation_message(@locker, "errors.lockers.locker_not_saved")
      respond_to do |format|
        format.html do
          flash.now[:alert] = message
          render :show, status: :unprocessable_content
        end
        # the field errors as before, plus the sentence to show
        format.json { render json: @locker.errors.to_hash.merge(error: message), status: :unprocessable_content }
      end
    end
  end

  def destroy
    @locker = Locker.find(params[:id])
    if @locker.destroy
      flash[:notice] = t('lockers.flash.removed')
      redirect_to lockers_path
    else
      redirect_to @locker,
                  alert: validation_message(@locker, "errors.lockers.locker_not_deleted", specifier: @locker.specifier)
    end
  end

  def bulk_edit
    # The Javascript on the frontend populates params[:id] with the selected locker IDs
    if Array.wrap(params[:id]).compact_blank.empty?
      flash[:alert] = I18n.t('errors.lockers.bulk_none_selected')
    elsif params[:bulk_delete]
      bulk_delete_lockers
    else
      bulk_update_lockers
    end

    redirect_to lockers_path(anchor: 'lockerInventory')
  end

  def price
    # Updates db value
    # The page leaves the value empty for a link without a product number; the model refuses that and anything else
    # that is not a product's number.
    LockerOption.locker_product_link =
      "gid://shopify/Product/#{params[:value]}"
    redirect_to lockers_path
  rescue ActiveRecord::RecordInvalid
    redirect_to lockers_path, alert: I18n.t('errors.lockers.product_link_invalid')
  end

  def enabled
    LockerOption.lockers_enabled = (params.require(:value) == 't')
    redirect_to lockers_path
  end

  private

  # Everything the index page shows: the inventory, the store product and the locker sizes.
  def load_index_page
    # For the locker rental form
    # This works on the basis that there's only one active locker rental
    @lockers =
      Locker.includes(locker_rentals: :rented_by).includes(
        :locker_size
      )

    # Link to makerstore object
    @locker_product_link = LockerOption.locker_product_link

    # Locker sizes stored in DB
    @locker_sizes = LockerSize.all
    # Locker sizes received from makerstore
    @locker_product = LockerOption.locker_product

    @local_lookup = @locker_sizes.index_by(&:shopify_gid)
  end

  # Delete button: a locker with any rental history is refused, one by one, and reported; the others
  # are deleted.
  def bulk_delete_lockers
    refused = []
    Locker.where(id: params[:id]).includes(:locker_rentals).find_each { |locker| refused << (locker.specifier.presence || "##{locker.id}") unless locker.destroy }
    if refused.empty?
      flash[:notice] = t('lockers.flash.bulk_deleted')
    else
      flash[:alert] = I18n.t('errors.lockers.bulk_not_deleted', lockers: Locker.sort_specifiers(refused).to_sentence)
    end
  end

  # Update button: the lockers the new values were refused for are named.
  def bulk_update_lockers
    failed = []
    Locker
      .where(id: params[:id])
      .includes(:locker_size)
      .find_each { |locker| failed << locker unless locker.update(locker_params) }

    if failed.empty?
      flash[:notice] = t('lockers.flash.bulk_updated')
    else
      flash[:alert] = I18n.t('errors.lockers.bulk_not_updated', refusals: refusals_of(failed))
    end
  end

  # "12 and 15: Specifier has already been taken.": the refused lockers grouped by the reasons they were refused for,
  # one group per distinct set of validation messages, each ending as a sentence.
  def refusals_of(lockers)
    lockers.group_by { |locker| ErrorSentences.of(locker) }
           .map { |reasons, refused| ErrorSentences.sentence("#{specifiers_of(refused)}: #{reasons}") }
           .join(" ")
  end

  # "12, 15 and #7": each locker's stored specifier (a refused edit has already assigned the new one
  # in memory), the one it was asked to have if it was never stored, or its id when it has none.
  def specifiers_of(lockers)
    lockers.map { |locker| locker.specifier_in_database.presence || locker.specifier.presence || "##{locker.id}" }
           .then { |specifiers| Locker.sort_specifiers(specifiers) }.to_sentence
  end

  # The numbers from the first to the last locker number (equal ends make one locker), or nil when
  # either end is not a whole number or the last is smaller than the first.
  def locker_number_range
    first, last = locker_range_create_params.values_at(:range_start, :range_end).map { |n| Integer(n, 10, exception: false) }
    (first..last) if first && last && first <= last
  end

  def locker_queries
    @locker_sizes = LockerSize.all
    @locker_product = LockerOption.locker_product
  end

  def locker_range_create_params
    params.permit(:range_start, :range_end, :locker_size_id, :available)
  end

  def locker_params
    # Permit the new notes and audience fields for unassigned lockers
    params.require(:locker).permit(:locker_size_id, :specifier, :available, :notes, :audience)
  end
end
