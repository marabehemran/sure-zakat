class ZakatsController < ApplicationController
  def show
    @profile = Current.user.zakat_profile || ZakatProfile.new(user: Current.user)
    calculator = Zakat::Calculator.new(user: Current.user, profile: @profile)
    @prices = calculator.prices
    @result = calculator.result
    @madhhab = Zakat::Madhhab.for(@profile.madhhab)
    @settings = @profile.persisted? ? @profile.account_settings.index_by(&:account_id) : {}
    @syncing = calculator.balances_updating?
    # Read only: rendering never creates the payment category.
    @payment_category = Current.family.categories.find_by(zakat_role: "primary")
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("zakats.show.title"), nil ] ]
  end

  def update
    profile = Current.user.zakat_profile || ZakatProfile.new(user: Current.user)

    if profile.update(profile_params)
      Category.find_or_create_zakat!(Current.family)
      redirect_to zakat_path, notice: t(".saved")
    else
      redirect_to zakat_path, alert: profile.errors.full_messages.to_sentence
    end
  end

  private
    def profile_params
      params.require(:zakat_profile).permit(:price_mode, :madhhab, :nisab_basis, :gold_price_per_gram, :silver_price_per_gram, :price_currency, :hawl_start_date)
    end
end
