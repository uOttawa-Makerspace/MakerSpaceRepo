# frozen_string_literal: true

class FaqsController < SessionsController
  include AdminOnly

  before_action :no_container, only: :index
  before_action :ensure_admin, except: :index

  def index
    @faqs = Faq.all
  end

  def new
    @faq = Faq.new
  end

  def create
    @faq = Faq.new(faq_params)
    if @faq.save
      flash.now[:notice] = "Created FAQ successfully"
      # make way for new faq
      @faq = Faq.new
      render :new
    else
      flash.now[:alert] = validation_message(@faq, "errors.faqs.not_created")
      render :new, status: :unprocessable_content
    end
  end

  def edit
    @faq = Faq.find(params[:id])
  end

  def update
    @faq = Faq.find(params[:id])
    if @faq.update(faq_params)
      flash[:notice] = "Done"
      redirect_to faqs_path
    else
      flash.now[:alert] = validation_message(@faq, "errors.faqs.not_updated")
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    if Faq.find(params[:id]).destroy
      flash[:notice] = "Entry deleted"
      redirect_to faqs_path
    end
  end

  # The client sends the ids of the FAQs in their new order; Faq.reorder! ignores anything that is not a FAQ id and
  # appends the FAQs that were not listed.
  def reorder
    Faq.reorder!(params[:data]) if params[:data].present?
    respond_to { |format| format.json { render json: "ping" } }
  end

  private

  # reorder doesn't use this
  def faq_params
    params.require(:faq).permit(
      :title_en,
      :title_fr,
      :body_en,
      :body_fr,
      :order
    )
  end
end
