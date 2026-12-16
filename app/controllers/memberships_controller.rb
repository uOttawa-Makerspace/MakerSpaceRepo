class MembershipsController < SessionsController
  include AdminOnly

  before_action :signed_in, except: [:index]
  before_action :ensure_admin, only: %i[admin_create_membership revoke]
  before_action :no_container, only: :index

  def index
    @membership_day = MembershipTier.find_by(title_en: "1 Day Membership") || MembershipTier.find_by(id: 1) || MembershipTier.first
    @membership_sem = MembershipTier.find_by(title_en: "1 Semester Membership") || MembershipTier.find_by(id: 2) || MembershipTier.second
    # the price table compares two different tiers; with fewer than two there is nothing to compare
    @show_prices = @membership_day.present? && @membership_sem.present? && @membership_day != @membership_sem
  end

  def your_memberships
    load_membership_data
    @membership = current_user.memberships.new # for the purchase form

    @is_user_cutoff = is_user_cutoff
  end
  
  def create
    refusal = purchase_refusal
    return redirect_to(refusal[:path], refusal[:flash] => refusal[:message]) if refusal

    start_purchase
  end

  def admin_create_membership
    user = User.find(params[:user_id])
    days = params[:extend_days].to_i

    if days.positive?
      grant_custom_membership(user, days)
    else
      flash[:alert] = "Please enter a valid number of days."
    end

    redirect_back(fallback_location: memberships_path)
  end

  def revoke
    Membership.find(params[:id]).revoke!
    flash[:notice] = "Membership revoked successfully."
    redirect_back(fallback_location: memberships_path)
  rescue Membership::NotRevocable => e
    flash[:alert] = e.message
    redirect_back(fallback_location: memberships_path)
  end

  private

  def grant_custom_membership(user, days)
    Membership.grant_custom!(user, days)
    flash[:notice] = "Custom membership added for #{days} days."
  rescue Membership::DuplicateGrant
    flash[:alert] = "The same custom membership was just added for this member."
  end

  # Why this purchase is refused before anything is saved, or nil. Checked in this order: the
  # renewal cutoff, a hidden tier, a faculty tier.
  def purchase_refusal
    if is_user_cutoff
      return { path: your_memberships_memberships_path, flash: :alert,
               message: t('memberships.purchase.purchase.cutoff_tooltip') }
    end

    tier = MembershipTier.find_by(id: membership_params[:membership_tier_id])
    if tier&.hidden?
      { path: memberships_path, flash: :alert, message: 'This membership is not available for purchase.' }
    elsif tier&.title_en.to_s.downcase.include?('faculty')
      { path: root_path, flash: :notice, message: 'Money can buy a lot of things, but not this one.' }
    end
  end

  # Sends the user to the checkout of their pending membership for the tier (made now if there is none). A
  # failure leaves the pending membership in place: it is reused by the next attempt.
  def start_purchase
    redirect_to checkout_page, allow_other_host: true
  rescue ActiveRecord::RecordInvalid => e
    redirect_to your_memberships_memberships_path, alert: validation_message(e.record, 'errors.memberships.not_created')
  rescue StandardError => e
    # Broad until the Shopify adapter raises a typed error: it reports a refusal (HTTP status, userErrors, no invoice
    # URL) as a plain RuntimeError, so no narrower family exists. Reported with the reference; nothing is charged.
    report_unexpected(e, source: 'memberships#create')
    redirect_to your_memberships_memberships_path,
                alert: I18n.t('errors.memberships.checkout_failed', reference: error_reference)
  end

  def load_membership_data
    @memberships = current_user.memberships.where(status: 'paid').order(created_at: :desc).preload(:membership_tier)
    @active_memberships = current_user.memberships.active.preload(:membership_tier)
  end
  
  def membership_params
    params.require(:membership).permit(:membership_tier_id)
  end

  # The payment page of the member's pending membership for the chosen tier: an https address on the payment
  # provider, checked by the model before it is returned (Payments::PayLink), or the home page for a tier with no
  # checkout.
  def checkout_page
    Membership.begin_purchase(current_user, membership_params[:membership_tier_id])
  end

  def is_user_cutoff
    load_membership_data unless @active_memberships 

    latest_end_date = @active_memberships.maximum(:end_date)

    if latest_end_date
      one_year_from_today = Time.zone.today + 1.year

      candidates = [
        Date.new(one_year_from_today.year, 4, 30),
        Date.new(one_year_from_today.year, 8, 31),
        Date.new(one_year_from_today.year, 12, 31)
      ]

      candidates += [
        Date.new(one_year_from_today.year + 1, 4, 30),
        Date.new(one_year_from_today.year + 1, 8, 31),
        Date.new(one_year_from_today.year + 1, 12, 31)
      ]

      # find the earliest cutoff date that is >= one_year_from_today
      cutoff_date = candidates.select { |d| d >= one_year_from_today }.min

      latest_end_date >= cutoff_date
    else
      false
    end
  end
end
