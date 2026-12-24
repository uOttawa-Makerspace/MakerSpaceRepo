class CouponCodesController < DevelopmentProgramsController
  include AdminOnly

  before_action :ensure_admin

  def index
    @coupon_codes = CouponCode.unclaimed
    @user_codes = CouponCode.claimed.includes(:display_user) if current_user.admin?
    @coupon_code = CouponCode.new
  end

  def create
    @coupon_code = CouponCode.new(coupon_code_params)
    if @coupon_code.save
      redirect_to coupon_codes_path,
                  notice: "Coupon code was successfully created."
    else
      @coupon_codes = CouponCode.unclaimed
      @user_codes = CouponCode.claimed.includes(:display_user)
      flash.now[:alert] = ErrorSentences.of(@coupon_code)
      render :index, status: :unprocessable_content
    end
  end

  def edit
    @coupon_code = CouponCode.find(params[:id])
    render :edit
  end

  def update
    @coupon_code = CouponCode.find(params[:id])
    if @coupon_code.update(coupon_code_params)
      redirect_to coupon_codes_path,
                  notice: "Coupon code was successfully updated."
    else
      flash.now[:alert] = ErrorSentences.of(@coupon_code)
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @coupon_code = CouponCode.find(params[:id])
    if @coupon_code.destroy
      redirect_to coupon_codes_path,
                  notice: "Coupon code was successfully deleted."
    else
      redirect_to coupon_codes_path,
                  alert: ErrorSentences.of(@coupon_code)
    end
  end

  def coupon_code_params
    params.require(:coupon_code).permit(:code, :cc_cost, :dollar_cost)
  end
end
