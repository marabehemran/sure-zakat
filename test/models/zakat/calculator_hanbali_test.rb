require "test_helper"

# Hanbali through the calculator (docs/zakat/madhhabs/hanbali.md §5). Prices:
# gold 100 per gram, silver 1.20 per gram, so the gold nisab is 8,500, the
# silver nisab 714, and the Hanbali cash nisab (the lower one) 714.
class Zakat::CalculatorHanbaliTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:empty)
    @family = @user.family
    @today = Date.current
    @profile = ZakatProfile.create!(user: @user, madhhab: "hanbali", gold_price_per_gram: 100, silver_price_per_gram: 1.2)
  end

  test "a Hanbali profile defaults to the lowest basis" do
    assert_equal "lowest", @profile.nisab_basis
    assert_equal 714, result.money_nisab
  end

  # T-B1
  test "cash nisab is the lower one: 1,000 all year gives 25" do
    cash(1000, since: 400)

    assert_equal 25, result.due
    @profile.update!(madhhab: "shafii")
    assert_equal 0, result.due, "Shafi'i on the gold basis: below 8,500"
  end

  # T-B2
  test "debts are deducted: 10,000 less a 3,000 card gives 175" do
    cash(10_000, since: 400)
    balance(account(CreditCard, nil), 400, 3000)

    assert_equal 175, result.due
    assert_equal 3000, result.debts
    assert_equal :liability_deducted, result.liabilities.first.rule_key
  end

  # T-B3
  test "a debt that takes the wealth below nisab: nothing due, with an alert" do
    cash(1000, since: 400)
    balance(account(Loan, nil), 400, 500)

    assert_equal 0, result.due
    assert result.alerts.any? { |a| a.key == :below_nisab_after_debts }
  end

  # T-B4, Q1
  test "a deferred mortgage counts in full" do
    cash(50_000, since: 400)
    balance(account(Loan, "mortgage"), 400, 200_000)

    assert_equal 0, result.due
  end

  # T-B5
  test "gold and silver are combined by parts" do
    metal(OtherAsset, "gold_savings", since: 400, weight_grams: 50, karat: 24)
    metal(OtherAsset, "silver_savings", since: 400, weight_grams: 300, purity: 1000)

    assert_in_delta 1.092, result.category(:combined).wealth_today, 0.001
    assert_in_delta 134, result.due, 0.001
  end

  # T-B6
  test "gold and cash are combined" do
    metal(OtherAsset, "gold_savings", since: 400, weight_grams: 40, karat: 24)
    cash(400, since: 400)

    assert_in_delta 110, result.due, 0.001
  end

  # T-B7
  test "trade goods below nisab mid-year break the hawl" do
    stock = account(OtherAsset, "inventory")
    balance(stock, 400, 5000)
    balance(stock, 250, 300)
    balance(stock, 249, 5000)

    combined = result.category(:combined)
    assert_equal @today - 249, combined.hawl_start
    assert_equal 0, result.due
  end

  # T-B8
  test "cash spent on gold keeps its hawl" do
    checking = cash(10_000, since: 400)
    balance(checking, 200, 5000)
    gold = account(OtherAsset, "gold_savings")
    @profile.account_settings.create!(account: gold, weight_grams: 50, karat: 24)
    balance(gold, 200, 5000)

    combined = result.category(:combined)
    assert_equal [ @today - 400 ], combined.completed.map(&:start_date)
    assert_equal 250, result.due
  end

  # T-B9
  test "new money completes the nisab with gold and starts the hawl that day" do
    metal(OtherAsset, "gold_savings", since: 500, weight_grams: 60, karat: 24)
    cash(300, since: 400)

    combined = result.category(:combined)
    assert_equal [ @today - 400 ], combined.completed.map(&:start_date)
    assert_in_delta 157.5, result.due, 0.001
  end

  # T-B12
  test "one day below the combined nisab breaks the hawl for everything" do
    checking = cash(800, since: 400)
    metal(OtherAsset, "gold_savings", since: 400, weight_grams: 10, karat: 24)
    balance(checking, 300, 100)
    balance(checking, 299, 800)

    combined = result.category(:combined)
    assert_equal @today - 299, combined.hawl_start
    assert_equal @today - 300, combined.broke_on
    assert_equal 0, result.due
  end

  # Q3
  test "a car accepted as a gift with trade intent is trade goods" do
    car = account(Vehicle, nil)
    @profile.account_settings.create!(account: car, intent: "trade", acquisition_method: "gift")
    balance(car, 400, 20_000)

    assert_equal 500, result.due
  end

  test "each category shows its share of the combined nisab" do
    cash(1000, since: 400)
    metal(OtherAsset, "gold_savings", since: 400, weight_grams: 10, karat: 24)

    assert_equal %i[combined cash gold], result.categories.map(&:key)
    assert_equal :combined, result.category(:cash).status
    assert_equal 10, result.category(:gold).wealth_today
  end

  test "pay everything now uses today's combined value after debts" do
    cash(10_000, since: 100)
    balance(account(CreditCard, nil), 100, 2000)

    assert_equal 0, result.due
    assert_equal 200, result.early_payment
  end

  test "with only one price entered the page asks for both" do
    @profile.update!(silver_price_per_gram: nil)
    cash(10_000, since: 400)

    assert_equal 8500, result.money_nisab
    assert result.alerts.any? { |a| a.key == :enter_both_prices }
    assert_equal 250, result.due
  end

  test "no prices: nothing is computed and the page asks for a price" do
    @profile.update!(gold_price_per_gram: nil, silver_price_per_gram: nil)
    cash(10_000, since: 400)

    assert_equal :price_missing, result.category(:combined).status
    assert result.alerts.any? { |a| a.key == :price_missing }
    assert_equal :incomplete, result.status
    assert_equal [ :lowest ], result.alerts.first.params[:metals]
    assert_nil result.due
    assert_nil result.category(:combined).due
    assert_nil result.early_payment
  end

  test "lowest ignores a stored zero and still uses the available price" do
    @profile.update_columns(gold_price_per_gram: 0)
    cash(1000, since: 400)

    assert_equal :complete, result.status
    assert_equal 714, result.money_nisab
    assert_equal 25, result.due
    assert result.alerts.any? { |alert| alert.key == :enter_both_prices }
  end

  test "a usable lowest basis cannot supply missing metal grams" do
    @profile.update!(silver_price_per_gram: nil)
    cash(10_000, since: 400)
    balance(account(OtherAsset, "silver_savings"), 400, 1000)

    assert_equal 8500, result.money_nisab
    assert_equal :incomplete, result.status
    assert_nil result.partial_due
    assert_nil result.due
    assert_equal [ :silver ], result.alerts.first.params[:metals]
  end

  test "Shafi'i results are unchanged by the Hanbali options" do
    @profile.update!(madhhab: "shafii")
    cash(10_000, since: 400)
    balance(account(CreditCard, nil), 400, 3000)

    assert_equal 250, result.due
    assert_equal 0, result.debts
    assert_not_includes result.categories.map(&:key), :combined
  end

  test "an older hawl start date fixes the combined anniversaries on consecutive days" do
    start = Date.new(2020, 6, 1)
    @today = Date.new(2026, 12, 15)
    cash(40_000, since: (@today - start).to_i)
    assert result.category(:combined).start_unknown, "without the date the start is before the window"
    @profile.update!(hawl_start_date: start)

    [ Date.new(2026, 12, 15), Date.new(2026, 12, 16) ].each do |today|
      @today = today
      assessment = result
      combined = assessment.category(:combined)
      assert_equal [ Date.new(2024, 4, 18), Date.new(2025, 4, 8), Date.new(2026, 3, 28) ], combined.completed.map(&:due_date)
      assert_equal Date.new(2027, 3, 18), assessment.nearest_due_date
      assert_equal 3000, assessment.due
      assert_not combined.start_unknown
    end
  end

  private
    def result
      Zakat::Calculator.new(user: @user, profile: @profile.reload, today: @today).result
    end

    def account(type, subtype)
      @family.accounts.create!(owner: @user, name: "#{type} #{subtype} #{SecureRandom.hex(3)}", balance: 0, currency: "USD",
                               accountable: type.new(subtype: subtype))
    end

    def cash(amount, since:)
      account(Depository, "checking").tap { |a| balance(a, since, amount) }
    end

    # Metal accounts are valued at pure grams x price; the balance only marks
    # the days the metal is held.
    def metal(type, subtype, since:, **setting)
      account(type, subtype).tap do |a|
        @profile.account_settings.create!(account: a, **setting)
        balance(a, since, 1)
      end
    end

    def balance(account, days_ago, amount)
      Balance.create!(account: account, date: @today - days_ago, currency: account.currency, balance: amount, start_cash_balance: amount)
    end
end
