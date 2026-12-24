class Admin::ContactInfosController < AdminAreaController
  before_action :load_space_options, only: %i[new create edit update]

  def index
    @contact_infos = ContactInfo.all.order(name: :asc)
  end

  def new
    @contact_info = ContactInfo.new(show_hours: true)
    @contact_info.opening_hours.build
  end

  def create
    @contact_info = ContactInfo.new
    assign_contact_info
    if @contact_info.save
      redirect_to admin_contact_infos_path,
                  notice: I18n.t("admin_pages.contact_infos.flash.created")
    else
      @contact_info.opening_hours.build if @contact_info.opening_hours.blank?
      render :new, status: :unprocessable_content
    end
  end

  def edit
    @contact_info = ContactInfo.find(params[:id])
    @contact_info.opening_hours.build if @contact_info.opening_hours.blank?
  end

  def update
    @contact_info = ContactInfo.find(params[:id])
    updated = I18n.t("admin_pages.contact_infos.flash.updated")
    save_form(:edit, "errors.admin.contact_infos.not_updated", updated, to: admin_contact_infos_path) do
      assign_contact_info
      @contact_info.save
    end
  end

  def destroy
    contact_info = ContactInfo.find(params[:id])
    write_flash(contact_info, "errors.admin.contact_infos.not_deleted", I18n.t("admin_pages.contact_infos.flash.deleted"), destroy: true) { contact_info.destroy }
    redirect_to admin_contact_infos_path
  end

  private

  def load_space_options
    @space_options = Space.options
  end

  # The space box sends a space or a typed label, which the model tells apart.
  def assign_contact_info
    fields = contact_infos_params
    @contact_info.assign_attributes(fields.except(:space_id))
    @contact_info.choose_space(fields[:space_id]) if fields.key?(:space_id)
  end

  def contact_infos_params
    params.expect(
      contact_info: [
      :name,
      :email,
      :address,
      :phone_number,
      :url,
      :show_hours,
      :space_id,
      # https://api.rubyonrails.org/classes/ActiveRecord/NestedAttributes/ClassMethods.html
      # neat stuff really
      opening_hours_attributes: [%i[
        id
        target_en
        target_fr
        notes_en
        notes_fr
        closed_all_week
        sunday_opening
        sunday_closing
        sunday_closed_all_day
        monday_opening
        monday_closing
        monday_closed_all_day
        tuesday_opening
        tuesday_closing
        tuesday_closed_all_day
        wednesday_opening
        wednesday_closing
        wednesday_closed_all_day
        thursday_opening
        thursday_closing
        thursday_closed_all_day
        friday_opening
        friday_closing
        friday_closed_all_day
        saturday_opening
        saturday_closing
        saturday_closed_all_day
        _destroy
      ]]
    ]
    )
  end
end
