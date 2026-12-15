require "test_helper"

class Zakat::HistoricalFxTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:empty)
    @family = @user.family
    @family.update!(currency: "ILS")
    @today = Date.current
    @profile = ZakatProfile.create!(user: @user, gold_price_per_gram: 100, silver_price_per_gram: 1)
  end

  test "same currency, exact and prior rates preserve decimals without looking ahead" do
    rate(600, "3.123456789123")
    rate(10, 4)
    fx = Zakat::CurrencyConverter.new(to: "ILS", window: (@today - 500)..@today)

    assert_equal 1, fx.rate("ILS", @today)
    assert_equal BigDecimal("3.123456789123"), fx.rate("USD", @today - 11)
    assert_equal 4, fx.rate("USD", @today - 10)
    assert_equal 4, fx.rate("USD", @today)
    assert_nil fx.rate("EUR", @today)
  end

  test "two USD hawls in ILS, loss of coverage and recovery" do
    account = holding(25_000, days: 800)
    payment(account, 250)
    historical = rate(800, 4)
    rate(0, 4)

    known = calculate
    assert_equal :complete, known.status
    assert_equal 2, known.category(:cash).completed.size
    assert_equal [ 5000, 1000, 4000 ], [ known.due, known.paid, known.remaining ]
    assert_equal 100_000, known.monthly.last.wealth[:cash]
    assert_equal 2500, known.monthly.sum(&:due)
    assert_equal 1000, known.monthly.sum(&:paid)

    historical.destroy!
    missing = calculate
    assert_equal :incomplete, missing.status
    assert_nil missing.due
    assert_nil missing.remaining
    assert_nil missing.category(:cash).hawl_start
    assert_nil missing.category(:cash).broke_on
    assert_empty missing.monthly
    assert_equal 2500, missing.early_payment
    assert_equal({ from: "USD", to: "ILS", purpose: :balance, first: @today - 800, last: @today - 1 }, missing.alerts.first.params)

    rate(801, 4)
    assert_equal 4000, calculate.remaining
  end

  test "future rate cannot remove a foreign component or restart local cash" do
    holding(50_000, currency: "ILS", days: 700)
    holding(2500)
    rate(-1, 4)
    result = calculate
    assert_equal :incomplete, result.status
    assert_nil result.category(:cash).wealth_today
    assert_nil result.category(:cash).broke_on
    assert_nil result.category(:cash).hawl_start
    assert_nil result.early_payment
    assert_nil result.due
  end

  test "zero and exempt foreign balances need no conversion" do
    holding(0)
    holding(20_000, type: OtherAsset, subtype: "collectibles")
    result = calculate
    assert_equal :complete, result.status
    assert_equal 0, result.remaining
    assert_empty result.alerts
  end

  test "an independent investment is unavailable while local cash remains known only under Shafii" do
    holding(10_000, currency: "ILS")
    holding(20_000, type: Investment, subtype: "brokerage")
    result = calculate
    assert_equal :partial, result.status
    assert_equal 250, result.partial_due
    assert_nil result.category(:shares).due
    assert_nil result.due
    @profile.update!(madhhab: "hanbali")
    combined = calculate
    assert_equal :incomplete, combined.status
    assert_nil combined.category(:combined).due
    assert_nil combined.early_payment
  end

  test "missing payment or refund FX preserves gross, estimate and unaffected months" do
    holding(10_000, currency: "ILS")
    account = holding(0)
    payment(account, 50)
    payment(account, -10)
    rate(0, 9)
    result = calculate
    assert_equal :partial, result.status
    assert_equal 250, result.due
    assert_equal 250, result.early_payment
    assert_nil result.partial_due
    assert_nil result.paid
    assert_nil result.remaining
    assert_nil result.advance_credit
    assert_equal 1, result.monthly.count { |month| month.paid.nil? }
    assert_equal :payment, result.alerts.first.params[:purpose]
    rate(5, 4)
    recovered = calculate
    assert_equal 160, recovered.monthly.sum(&:paid)
    assert_equal 90, recovered.remaining
  end

  test "debt requires FX only under Hanbali and only at settlement and today" do
    holding(10_000, currency: "ILS")
    holding(500, type: Loan, subtype: nil)
    assert_equal 250, calculate.due
    @profile.update!(madhhab: "hanbali")
    rate(0, 4)
    result = calculate
    assert_nil result.due
    assert_equal :incomplete, result.status
    assert_equal @today - 400, result.category(:combined).hawl_start
    assert_equal :debt, result.alerts.first.params[:purpose]
    assert_equal 200, result.early_payment
    rate(60, 3)
    assert_equal 212.5, calculate.due
  end

  test "only today's estimate is blocked by new unconvertible debt" do
    @profile.update!(madhhab: "hanbali")
    holding(10_000, currency: "ILS")
    holding(500, days: 1, type: CreditCard, subtype: nil)
    result = calculate
    assert_equal :partial, result.status
    assert_equal 250, result.remaining
    assert_nil result.debts
    assert_nil result.early_payment
  end

  test "manual metal currency needs today's conversion even for weighed gold" do
    @profile.update!(price_currency: "USD")
    gold = holding(1, currency: "ILS", type: OtherAsset, subtype: "gold_savings")
    @profile.account_settings.create!(account: gold, weight_grams: 100, karat: 24)
    result = calculate
    assert_equal :incomplete, result.status
    assert_nil result.due
    assert_equal :metal, result.alerts.first.params[:purpose]
    rate(0, 4)
    assert_equal 1000, calculate.due
  end

  test "manual start ignores earlier missing balances but monthly snapshots stay unavailable" do
    @profile.update!(hawl_start_date: @today - 100)
    holding(20_000)
    rate(100, 4)
    result = calculate
    assert_equal @today - 100, result.category(:cash).hawl_start
    assert_equal 0, result.remaining
    assert_nil result.monthly.first.wealth[:cash]
    assert_equal 80_000, result.monthly.last.wealth[:cash]
    assert_equal :monthly, result.alerts.first.params[:purpose]
  end

  test "trade needs monetary coverage on the anniversary, not at acquisition" do
    holding(10_000, type: OtherAsset, subtype: "inventory")
    rate(30, 4)
    assert_nil calculate.due
    rate(60, 3)
    result = calculate
    assert_equal 750, result.due
    assert_equal 1000, result.early_payment
  end

  test "foreign weighed gold needs no account conversion unless its book flow is read as a purchase" do
    cash = holding(20_000, currency: "ILS", days: 500)
    gold = holding(1, type: OtherAsset, subtype: "gold_savings")
    @profile.account_settings.create!(account: gold, weight_grams: 100, karat: 24)
    assert_equal 750, calculate.due
    @profile.update!(madhhab: "hanbali")
    independent = calculate
    assert_equal 750, independent.due, "no cash left that day: the gold is a new lot at its weighed value"
    assert_empty independent.alerts

    Balance.create!(account: cash, currency: "ILS", date: @today - 400, balance: 15_000, start_cash_balance: 15_000)
    result = calculate
    assert_nil result.due
    assert_equal :flow, result.alerts.first.params[:purpose]
    assert_equal 625, result.early_payment
  end

  test "payments outside settlement affect only their own month" do
    holding(10_000, currency: "ILS", days: 1)
    payment(holding(0), 100)
    result = calculate
    assert_equal :partial, result.status
    assert_equal 0, result.paid
    assert_equal 0, result.remaining
    assert_equal 1, result.monthly.count { |month| month.paid.nil? }
  end

  test "invalid quotes are rejected by the shared exchange rate model" do
    [ 0, -1, BigDecimal("NaN"), BigDecimal("Infinity") ].each do |value|
      quote = ExchangeRate.new(from_currency: "USD", to_currency: "ILS", date: @today, rate: value)
      assert_not quote.valid?
      assert quote.errors[:rate].any?
    end
  end

  test "new foreign inventory preserves known trade obligations without a current estimate" do
    holding(10_000, currency: "ILS", days: 800, type: OtherAsset, subtype: "inventory")
    known = calculate
    assert_equal 500, known.due
    holding(1000, days: 0, type: OtherAsset, subtype: "inventory")

    result = calculate
    trade = result.category(:trade)
    assert_equal known.category(:trade).completed.map(&:due_date), trade.completed.map(&:due_date)
    assert_equal known.category(:trade).hawl_start, trade.hawl_start
    assert_equal known.category(:trade).due_date, trade.due_date
    assert_equal :partial, result.status
    assert_equal 500, result.due
    assert_equal 500, result.remaining
    assert_equal known.monthly.map(&:due), result.monthly.map(&:due)
    assert_nil result.monthly.last.wealth[:trade]
    assert_nil result.early_payment
    assert_nil trade.value_today
    assert_empty trade.lots
    assert result.alerts.any? { |alert| alert.key == :fx_missing }
  end

  private
    def calculate
      Zakat::Calculator.new(user: @user, profile: @profile, today: @today).result
    end

    def holding(amount, currency: "USD", days: 400, type: Depository, subtype: "checking")
      account = @family.accounts.create!(owner: @user, name: "#{currency} #{type}", balance: 0, currency: currency,
                                         accountable: type.new(subtype: subtype))
      Balance.create!(account: account, currency: currency, date: @today - days, balance: amount, start_cash_balance: amount)
      account
    end

    def payment(account, amount)
      create_transaction(account: account, currency: "USD", amount: amount, date: @today - 5,
                         category: Category.find_or_create_zakat!(@family))
    end

    def rate(days, value)
      ExchangeRate.create!(from_currency: "USD", to_currency: "ILS", date: @today - days, rate: value)
    end
end
