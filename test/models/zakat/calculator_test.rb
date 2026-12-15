require "test_helper"

class Zakat::CalculatorTest < ActiveSupport::TestCase
  include EntriesTestHelper

  # Gold at 100 per gram: money nisab = 85 g x 100 = 8,500 USD.
  setup do
    @user = users(:empty)
    @family = @user.family
    @today = Date.current
    @profile = ZakatProfile.create!(user: @user, gold_price_per_gram: 100, silver_price_per_gram: 1)
  end

  # Spec test 1
  test "below nisab: no zakat" do
    cash(8000, since: 500)

    category = result.category(:cash)
    assert_equal :complete, result.status
    assert_equal :below_nisab, category.status
    assert_equal 0, result.due
    assert_equal 500, category.short_of_nisab
  end

  # Spec test 2
  test "above nisab but hawl not complete: due date in Gregorian and Hijri" do
    cash(10_000, since: 100)

    category = result.category(:cash)
    start = @today - 100
    assert_equal :in_hawl, category.status
    assert_equal start, category.hawl_start
    assert_equal Zakat::HijriDate.anniversary(start), category.due_date
    assert_equal Zakat::HijriDate.from_date(category.due_date).to_s, category.due_date_hijri.to_s
    assert_equal 0, result.due
    assert_equal Zakat::HijriDate.anniversary(start), result.nearest_due_date
  end

  # Spec test 3
  test "above nisab all year: 2.5 percent" do
    cash(10_000, since: 400)

    assert_equal :due, result.category(:cash).status
    assert_equal 250, result.due
    assert_equal 250, result.remaining
    assert_equal 250, result.early_payment
  end

  # Spec test 4
  test "hawl break: dropping below nisab for one day restarts the hawl" do
    account = cash(10_000, since: 500)
    balance(account, 300, 8000)
    balance(account, 299, 10_000)

    category = result.category(:cash)
    assert_equal @today - 299, category.hawl_start
    assert_equal :in_hawl, category.status
    assert_equal 0, result.due
  end

  test "a break after the user's hawl start date raises an alert" do
    account = cash(10_000, since: 700)
    balance(account, 300, 8000)
    balance(account, 299, 10_000)
    @profile.update!(hawl_start_date: @today - 600)

    alert = result.alerts.find { |a| a.key == :hawl_broke }
    assert_equal @today - 300, alert.params[:broke_on]
    assert_equal @today - 299, alert.params[:new_start]
  end

  # Spec test 5
  test "lots: mid-year salary gets its own due date and a withdrawal takes the newest lot first" do
    account = cash(10_000, since: 500)
    balance(account, 100, 15_000)
    balance(account, 50, 13_000)

    lots = result.category(:cash).lots
    assert_equal [ Zakat::HijriDate.anniversary(@today - 500), @today - 100 ], lots.map(&:start_date)
    assert_equal [ 10_000, 3000 ], lots.map(&:amount)
    assert_equal Zakat::HijriDate.anniversary(@today - 100), lots.last.due_date
    assert_equal 250, result.due
  end

  test "a completed year stays owed after the money is spent" do
    account = cash(10_000, since: 400)
    balance(account, 10, 0)

    assert_equal :due, result.category(:cash).status
    assert_equal 250, result.due
  end

  test "zakat is on the value on the due date, not today's value" do
    account = cash(10_000, since: 400)
    balance(account, 10, 20_000)

    assert_equal 250, result.due
    assert_equal 500, result.early_payment, "paying early covers today's full balance"
  end

  test "each completed year is owed separately, less Zakat category payments" do
    account = cash(10_000, since: 800)
    zakat = Category.find_or_create_zakat!(@family)
    create_transaction(account: account, amount: 250, category: zakat, date: @today - 5)

    assert_equal 2, result.category(:cash).completed.size
    assert_equal 500, result.due
    assert_equal 250, result.paid
    assert_equal 250, result.remaining
  end

  # Spec test 6
  test "debts are not deducted" do
    cash(10_000, since: 400)
    card = account(CreditCard, nil)
    balance(card, 400, 50_000)

    assert_equal 250, result.due
    liability = result.liabilities.find { |item| item.account == card }
    assert_equal :liability_not_deducted, liability.rule_key
    assert_equal 50_000, liability.balance
  end

  # Spec test 7
  test "no combining: cash and gold each below nisab give zero even if the sum is above" do
    cash(8000, since: 400)
    gold = account(OtherAsset, "gold_savings")
    setting(gold, weight_grams: 80, karat: 24)
    balance(gold, 400, 8000)

    assert_equal :below_nisab, result.category(:cash).status
    assert_equal :below_nisab, result.category(:gold).status
    assert_equal 0, result.due
  end

  # Spec test 8
  test "house and personal car are exempt; shares count at 100 percent or the company percent" do
    house = account(Property, "single_family_home")
    car = account(Vehicle, nil)
    shares = account(Investment, "brokerage")
    fund = account(Investment, "mutual_fund")
    setting(fund, company_zakatable_percent: 40)
    [ house, car ].each { |a| balance(a, 400, 500_000) }
    balance(shares, 400, 10_000)
    balance(fund, 400, 10_000)

    assert_equal 0, line(house).zakatable_amount
    assert_equal 0, line(car).zakatable_amount
    assert_equal 10_000, line(shares).zakatable_amount
    assert_equal 4000, line(fund).zakatable_amount
    assert_equal 350, result.due
  end

  # Spec test 9
  test "locked retirement is exempt; withdrawable counts at its percent" do
    locked = account(Investment, "401k")
    open = account(Investment, "roth_ira")
    setting(open, withdrawable: true, zakatable_percent: 60)
    balance(locked, 400, 100_000)
    balance(open, 400, 20_000)

    assert_equal :locked_account, line(locked).rule_key
    assert_equal 0, line(locked).zakatable_amount
    assert_equal 12_000, line(open).zakatable_amount
    assert_equal 300, result.due
  end

  # Spec test 10
  test "foreign currency uses the same day's rate" do
    euros = account(Depository, "savings", currency: "EUR")
    balance(euros, 400, 10_000)
    rate("EUR", 400, 1.1)
    rate("EUR", 200, 0.5)
    rate("EUR", 190, 1.2)

    category = result.category(:cash)
    assert_equal @today - 190, category.hawl_start, "a low rate for ten days breaks the hawl"
    assert_equal 1.2, line(euros).fx_rate
    assert_equal 12_000, line(euros).zakatable_amount
  end

  test "a negative balance counts as zero with a warning" do
    cash(10_000, since: 400)
    overdrawn = cash(-500, since: 10)

    assert_equal 0, line(overdrawn).zakatable_amount
    assert_includes line(overdrawn).notes, :negative_balance
    assert result.alerts.any? { |a| a.key == :negative_balance && a.params[:account] == overdrawn }
    assert_equal 250, result.due
  end

  # Spec test 13
  test "worn jewelry is exempt; 100 g of 21k gold is 87.5 g pure and above nisab" do
    worn = account(OtherAsset, "worn_jewelry")
    setting(worn, weight_grams: 500, karat: 21)
    balance(worn, 400, 50_000)
    hoard = account(OtherAsset, "hoarded_jewelry")
    setting(hoard, weight_grams: 100, karat: 21)
    balance(hoard, 400, 9000)

    gold = result.category(:gold)
    assert_equal 0, line(worn).zakatable_amount
    assert_equal 87.5, gold.wealth_today
    assert_equal :due, gold.status
    assert_equal 218.75, result.due, "2.5% of 87.5 g x 100 per gram (spec 4.7)"
  end

  test "weighed gold is valued at pure grams times the price, not the balance" do
    gold = account(OtherAsset, "gold_savings")
    setting(gold, weight_grams: 100, karat: 24)
    balance(gold, 400, 1)

    assert_equal 10_000, line(gold).zakatable_amount
    assert_equal 250, result.due
  end

  test "a balance drop on an insolvent receivable raises a balance-dropped alert" do
    receivable = account(OtherAsset, "receivable")
    setting(receivable, debtor_status: "insolvent")
    balance(receivable, 400, 5000)
    balance(receivable, 20, 3000)

    alert = result.alerts.find { |a| a.key == :receivable_balance_dropped }
    assert_equal receivable, alert.params[:account]
    assert_equal 2000, alert.params[:amount]
    assert_equal receivable.currency, alert.params[:currency]
  end

  test "no balance-dropped alert while the insolvent receivable is unchanged" do
    receivable = account(OtherAsset, "receivable")
    setting(receivable, debtor_status: "insolvent")
    balance(receivable, 400, 5000)

    assert result.alerts.none? { |a| a.key == :receivable_balance_dropped }
  end

  test "gold without a weight uses its money value at today's price" do
    gold = account(OtherAsset, "gold_savings")
    balance(gold, 400, 8400)

    assert_equal 84, result.category(:gold).wealth_today
    assert_equal :below_nisab, result.category(:gold).status
    assert_includes line(gold).notes, :add_weight_for_accurate_nisab
  end

  # Spec test 14
  test "receivable from a solvent debtor counts; from an insolvent one it does not" do
    solvent = account(OtherAsset, "receivable")
    insolvent = account(OtherAsset, "receivable")
    setting(insolvent, debtor_status: "insolvent")
    balance(solvent, 400, 10_000)
    balance(insolvent, 400, 90_000)

    assert_equal 10_000, line(solvent).zakatable_amount
    assert_equal 0, line(insolvent).zakatable_amount
    assert_equal 250, result.due
  end

  # Spec test 15
  test "trade inventory below nisab mid-year but above at the hawl end is zakatable" do
    stock = account(OtherAsset, "inventory")
    balance(stock, 400, 10_000)
    balance(stock, 300, 2000)
    balance(stock, 200, 10_000)

    category = result.category(:trade)
    assert_equal :due, category.status
    assert_equal [ 10_000 ], category.completed.map(&:amount)
    assert_equal 250, result.due
  end

  # Spec test 16
  test "trade intent: bought for trade counts, inherited does not, personal to trade stays exempt" do
    bought = account(Property, nil)
    setting(bought, intent: "trade", acquisition_method: "purchase")
    inherited = account(Property, nil)
    setting(inherited, intent: "trade", acquisition_method: "inheritance")
    later = account(Vehicle, nil)
    setting(later, new_intent: "trade", intent_changed_on: @today - 400)
    [ bought, inherited, later ].each { |a| balance(a, 400, 20_000) }

    assert_equal 20_000, line(bought).zakatable_amount
    assert_equal 0, line(inherited).zakatable_amount
    assert_equal 0, line(later).zakatable_amount
    assert_equal 500, result.due
  end

  test "trade intent: trade to personal stops on the change date" do
    land = account(Property, nil)
    setting(land, intent: "trade", acquisition_method: "purchase", new_intent: "personal", intent_changed_on: @today - 100)
    balance(land, 400, 20_000)

    assert_equal :empty, result.category(:trade).status
    assert_equal 0, result.due
  end

  # Spec test 17
  test "a Zakat category payment reduces the remaining amount" do
    account = cash(10_000, since: 400)
    zakat = Category.find_or_create_zakat!(@family)
    create_transaction(account: account, amount: 100, category: zakat, date: @today - 5)

    assert_equal 250, result.due
    assert_equal 100, result.paid
    assert_equal 150, result.remaining
  end

  test "overpayment shows as advance credit" do
    account = cash(10_000, since: 400)
    zakat = Category.find_or_create_zakat!(@family)
    create_transaction(account: account, amount: 300, category: zakat, date: @today - 5)

    assert_equal 0, result.remaining
    assert_equal 50, result.advance_credit
  end

  # Spec test 19
  test "disabled, draft and pending-deletion accounts are excluded; excluded from reports is included" do
    cash(10_000, since: 400).update!(exclude_from_reports: true)
    %w[disabled draft pending_deletion].each { |status| cash(100_000, since: 400).update_column(:status, status) }

    assert_equal 1, result.line_items.size
    assert_equal 250, result.due
  end

  test "missing price: no money nisab and an alert" do
    @profile.update!(gold_price_per_gram: nil)
    cash(10_000, since: 400)

    assert_nil result.money_nisab
    assert_equal :price_missing, result.category(:cash).status
    assert result.alerts.any? { |a| a.key == :price_missing }
    assert_equal :incomplete, result.status
    assert_nil result.due
    assert_nil result.remaining
    assert_nil result.early_payment
    assert_nil result.advance_credit
    assert_empty result.monthly
  end

  test "a stored zero silver basis cannot be replaced by the gold price" do
    @profile.update_columns(nisab_basis: "silver", silver_price_per_gram: 0)
    cash(100, since: 400)

    assert_nil result.money_nisab
    assert_nil result.category(:cash).due
    assert_equal [ :silver ], result.alerts.first.params[:metals]

    @profile.update!(silver_price_per_gram: 1)
    assert_equal 595, result.money_nisab
    assert_equal 0, result.due
  end

  test "a missing cash basis preserves an independent silver assessment" do
    @profile.update!(gold_price_per_gram: nil)
    silver = account(OtherAsset, "silver_savings")
    balance(silver, 400, 1000)
    assert_equal :complete, result.status
    assert_equal 25, result.due
    assert_empty result.alerts

    cash(10_000, since: 400)
    assert_equal :partial, result.status
    assert_equal 25, result.category(:silver).due
    assert_equal 25, result.partial_due
    assert_nil result.due
    assert_nil result.remaining
  end

  test "unweighed silver needs its own price even with a valid gold basis" do
    @profile.update!(silver_price_per_gram: nil)
    cash(10_000, since: 400)
    balance(account(OtherAsset, "silver_savings"), 400, 1000)

    assert_equal :partial, result.status
    assert_equal 250, result.partial_due
    assert_equal [ :silver ], result.alerts.first.params[:metals]
    assert_nil result.category(:silver).wealth_today
    assert_nil result.category(:silver).short_of_nisab
  end

  test "exempt accounts alone do not require metal prices" do
    @profile.update!(gold_price_per_gram: nil, silver_price_per_gram: nil)
    account(OtherAsset, "collectibles")

    assert_equal :no_eligible_accounts, result.status
    assert_nil result.due
    assert_empty result.alerts
  end

  test "line items carry the rule, source, percent and FX rate" do
    account = cash(10_000, since: 400)

    item = line(account)
    assert_equal :cash, item.category
    assert_equal :cash_deposit, item.rule_key
    assert_equal :seekersguidance_savings, item.source_key
    assert_equal 100, item.percent
    assert_equal 1, item.fx_rate
  end

  test "monthly breakdown covers the last 12 months" do
    cash(10_000, since: 400)

    assert_equal 12, result.monthly.size
    assert_equal @today.beginning_of_month, result.monthly.last.month
    assert_equal 10_000, result.monthly.last.wealth[:cash]
  end

  test "balances are updating while an account or the family syncs" do
    account = cash(10_000, since: 400)
    calculator = Zakat::Calculator.new(user: @user, profile: @profile)
    assert_not calculator.balances_updating?

    sync = Sync.create!(syncable: account)
    assert Zakat::Calculator.new(user: @user, profile: @profile).balances_updating?

    sync.update_column(:status, "completed")
    Sync.create!(syncable: @family)
    assert Zakat::Calculator.new(user: @user, profile: @profile).balances_updating?
  end

  test "both schools recognize the second cash anniversary on its original Hijri day" do
    @today = Zakat::HijriDate.new(1446, 1, 1).to_date
    start = Zakat::HijriDate.new(1444, 1, 1).to_date
    cash(10_000, since: (@today - start).to_i)

    %w[shafii hanbali].each do |school|
      @profile.update!(madhhab: school)
      assessment = result
      category = assessment.category(school == "hanbali" ? :combined : :cash)
      assert_equal [ Zakat::HijriDate.new(1445, 1, 1).to_date, @today ], category.completed.map(&:due_date)
      assert_equal 500, assessment.due
      assert_equal 500, assessment.remaining
    end
  end

  test "an older hawl start date fixes the anniversaries on consecutive days" do
    start = Date.new(2020, 6, 1)
    @today = Date.new(2026, 12, 15)
    cash(40_000, since: (@today - start).to_i)
    assert result.category(:cash).start_unknown, "without the date the start is before the window"
    @profile.update!(hawl_start_date: start)

    [ Date.new(2026, 12, 15), Date.new(2026, 12, 16) ].each do |today|
      @today = today
      assessment = result
      category = assessment.category(:cash)
      assert_equal [ Date.new(2024, 4, 18), Date.new(2025, 4, 8), Date.new(2026, 3, 28) ], category.completed.map(&:due_date)
      assert_equal Date.new(2027, 3, 18), assessment.nearest_due_date
      assert_equal 3000, assessment.due
      assert_not category.start_unknown
    end
  end

  test "a restart on a known date is not labeled estimated, but the notice stays for the earlier hawl" do
    account = cash(40_000, since: 1500)
    balance(account, 300, 100)
    balance(account, 299, 40_000)

    assessment = result
    category = assessment.category(:cash)
    assert_equal 2, category.completed.size, "the years before the break stay owed"
    assert category.start_unknown
    assert_equal @today - 299, category.hawl_start
    assert_equal Zakat::HijriDate.anniversary(@today - 299), assessment.nearest_due_date
    assert_not assessment.nearest_due_date_estimated?
    assert assessment.alerts.any? { |alert| alert.key == :start_unknown }
  end

  test "a Zakat payment dated before the window is not counted as paid" do
    start = Date.new(2020, 6, 1)
    @today = Date.new(2026, 12, 15)
    account = cash(40_000, since: (@today - start).to_i)
    @profile.update!(hawl_start_date: start)
    zakat = Category.find_or_create_zakat!(@family)
    create_transaction(account: account, amount: 1000, category: zakat, date: Date.new(2023, 12, 1))

    assessment = result
    assert_equal Date.new(2023, 4, 30), assessment.category(:cash).completed.first.start_date
    assert_equal 0, assessment.paid
    assert_equal 3000, assessment.remaining
  end

  private
    def result
      Zakat::Calculator.new(user: @user, profile: @profile.reload, today: @today).result
    end

    def account(type, subtype, currency: "USD")
      @family.accounts.create!(owner: @user, name: "#{type} #{subtype} #{SecureRandom.hex(3)}", balance: 0, currency: currency,
                               accountable: type.new(subtype: subtype))
    end

    def cash(amount, since:)
      account(Depository, "checking").tap { |a| balance(a, since, amount) }
    end

    # One balance row `days_ago`; later days carry it forward.
    def balance(account, days_ago, amount)
      Balance.create!(account: account, date: @today - days_ago, currency: account.currency, balance: amount, start_cash_balance: amount)
    end

    def setting(account, **attrs)
      @profile.account_settings.create!(account: account, **attrs)
    end

    def rate(from, days_ago, value)
      ExchangeRate.create!(from_currency: from, to_currency: "USD", date: @today - days_ago, rate: value)
    end

    def line(account)
      result.line_items.find { |item| item.account == account }
    end
end
