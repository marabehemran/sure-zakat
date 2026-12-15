require "test_helper"

# A weighed gold or silver account is worth pure grams x price; its balance is
# only a book value. Without that metal's price its value is unknown, so the
# assessment needs the price (DECISIONS T17, as changed). Silver is 2 per
# gram and the nisab basis is silver (595 g, 1,190 in money); gold has no
# price. 200 g of 24k gold is recorded with a balance of 1.
class Zakat::UnpricedWeighedMetalTest < ActiveSupport::TestCase
  setup do
    @user = users(:empty)
    @family = @user.family
    @today = Date.current
    @profile = ZakatProfile.create!(user: @user, gold_price_per_gram: nil, silver_price_per_gram: 2, nisab_basis: "silver")
  end

  test "shafii: weighed gold without a price needs the price, never its balance" do
    gold = weighed_gold(since: 400)

    assessment = result
    category = assessment.category(:gold)
    assert_equal :price_missing, category.status
    assert_nil category.due
    assert_nil category.value_today
    assert_equal :incomplete, assessment.status
    assert_not_final(assessment)
    assert_equal [ :gold ], price_alert(assessment).params[:metals]

    row = assessment.line_items.find { |item| item.account == gold }
    assert_nil row.zakatable_amount
    assert_includes row.notes, :price_missing
    assert_not_includes row.notes, :fx_missing
  end

  test "shafii: weighed gold held earlier in the window still needs the price" do
    gold = weighed_gold(since: 400)
    balance(gold, 100, 0)

    assert_equal :price_missing, result.category(:gold).status
    assert_equal [ :gold ], price_alert(result).params[:metals]
  end

  test "shafii: cash keeps its known amount as a subtotal" do
    weighed_gold(since: 400)
    cash(10_000, since: 400)

    assessment = result
    assert_equal :partial, assessment.status
    assert_equal 250, assessment.category(:cash).due
    assert_equal 250, assessment.partial_due
    assert_not_final(assessment)
  end

  test "hanbali: weighed gold without a price makes the combined assessment need the price" do
    @profile.update!(madhhab: "hanbali", nisab_basis: "silver")
    gold = weighed_gold(since: 400)
    cash(10_000, since: 400)

    assessment = result
    assert_equal :price_missing, assessment.category(:combined).status
    assert_nil assessment.category(:combined).due
    assert_nil assessment.category(:combined).value_today
    assert_nil assessment.category(:gold).value_today
    assert_equal :incomplete, assessment.status
    assert_nil assessment.partial_due
    assert_not_final(assessment)
    assert_equal [ :gold ], price_alert(assessment).params[:metals]
    assert_nil assessment.line_items.find { |item| item.account == gold }.zakatable_amount
  end

  %w[shafii hanbali].each do |madhhab|
    test "#{madhhab}: a weighed account never positive in the window needs no price" do
      @profile.update!(madhhab: madhhab, nisab_basis: "silver")
      gold = account(OtherAsset, "gold_savings")
      @profile.account_settings.create!(account: gold, weight_grams: 200, karat: 24)
      balance(gold, 400, 0)
      cash(10_000, since: 400)

      assessment = result
      assert_equal :complete, assessment.status
      assert_equal 250, assessment.due
      assert_empty assessment.alerts.select { |alert| alert.key == :price_missing }
    end

    test "#{madhhab}: unweighed gold without a price keeps needing the price" do
      @profile.update!(madhhab: madhhab, nisab_basis: "silver")
      balance(account(OtherAsset, "gold_savings"), 400, 20_000)

      assessment = result
      assert_equal :price_missing, assessment.category(madhhab == "hanbali" ? :combined : :gold).status
      assert_nil assessment.due
      assert_equal [ :gold ], price_alert(assessment).params[:metals]
    end

    test "#{madhhab}: a gold price that cannot be converted stays an exchange rate gap" do
      @profile.update!(madhhab: madhhab, nisab_basis: "silver", gold_price_per_gram: 100, price_currency: "EUR")
      weighed_gold(since: 400)

      assessment = result
      assert_equal :fx_missing, assessment.category(madhhab == "hanbali" ? :combined : :gold).status
      assert_nil assessment.due
    end
  end

  # Hanbali, with fixed dates: cash 40,000 since 2023-07-19 completes hawls on
  # 2024-07-08 and 2025-06-27 (1,000 each). The walk stops on the first day a
  # weighed metal without a price is held, and keeps the hawls completed
  # strictly before it (DECISIONS T35).
  { gold: { gold_price_per_gram: nil, silver_price_per_gram: 2 },
    silver: { gold_price_per_gram: 100, silver_price_per_gram: nil } }.each do |metal, prices|
    test "hanbali: #{metal} without a price keeps the hawls completed before it was held" do
      hanbali(**prices)
      cash_on(Date.new(2023, 7, 19), 40_000)
      weighed_on(metal, Date.new(2025, 6, 28))

      assessment = result
      combined = assessment.category(:combined)
      assert_equal :price_missing, combined.status
      assert_equal [ Date.new(2024, 7, 8), Date.new(2025, 6, 27) ], combined.completed.map(&:due_date)
      assert_equal [ 40_000, 40_000 ], combined.completed.map(&:amount)
      assert_equal 2000, combined.known_due
      assert_nil combined.due
      assert_nil combined.due_date
      assert_empty combined.lots
      assert_equal :partial, assessment.status
      assert_equal 2000, assessment.partial_due
      assert_nil assessment.paid
      assert_nil assessment.nearest_due_date
      assert_not_final(assessment)
      assert_equal [ metal ], price_alert(assessment).params[:metals]
      assert_empty assessment.alerts.select { |alert| alert.key == :fx_missing }
    end
  end

  test "hanbali: metal held since the first window day leaves nothing known" do
    hanbali(gold_price_per_gram: nil, silver_price_per_gram: 2)
    cash_on(Date.new(2023, 7, 19), 40_000)
    weighed_on(:gold, Date.new(2020, 1, 1))

    assessment = result
    assert_equal :price_missing, assessment.category(:combined).status
    assert_empty assessment.category(:combined).completed
    assert_nil assessment.category(:combined).known_due
    assert_equal :incomplete, assessment.status
    assert_nil assessment.partial_due
    assert_not_final(assessment)
  end

  test "hanbali: metal first held on the second anniversary keeps only the first hawl" do
    hanbali(gold_price_per_gram: nil, silver_price_per_gram: 2)
    cash_on(Date.new(2023, 7, 19), 40_000)
    weighed_on(:gold, Date.new(2025, 6, 27))

    combined = result.category(:combined)
    assert_equal [ Date.new(2024, 7, 8) ], combined.completed.map(&:due_date)
    assert_equal 1000, combined.known_due
    assert_equal 1000, result.partial_due
  end

  test "hanbali: debts on the due dates are deducted from the known part" do
    hanbali(gold_price_per_gram: nil, silver_price_per_gram: 2)
    cash_on(Date.new(2023, 7, 19), 40_000)
    on(account(Loan, nil), Date.new(2023, 7, 19), 4000)
    weighed_on(:gold, Date.new(2025, 6, 28))

    assessment = result
    assert_equal [ 36_000, 36_000 ], assessment.category(:combined).completed.map(&:amount)
    assert_equal 1800, assessment.partial_due
  end

  test "hanbali: an exchange rate gap before the metal keeps only hawls before that gap" do
    hanbali(gold_price_per_gram: nil, silver_price_per_gram: 2)
    cash_on(Date.new(2023, 7, 19), 40_000)
    euro = @family.accounts.create!(owner: @user, name: "Euro savings", balance: 0, currency: "EUR",
                                    accountable: Depository.new(subtype: "savings"))
    on(euro, Date.new(2025, 1, 1), 1000)
    weighed_on(:gold, Date.new(2025, 6, 28))

    assessment = result
    combined = assessment.category(:combined)
    assert_equal :fx_missing, combined.status
    assert_equal [ Date.new(2024, 7, 8) ], combined.completed.map(&:due_date)
    assert_equal 1000, assessment.partial_due
    assert_not_final(assessment)
    gaps = assessment.alerts.select { |alert| alert.key == :fx_missing }.map { |alert| alert.params[:from] }
    assert_equal [ "EUR" ], gaps.uniq
    assert_equal [ :gold ], price_alert(assessment).params[:metals]
  end

  test "hanbali: unpriced gold sold before the hawl start leaves its months unknown, with no exchange rate gap" do
    @profile.update!(madhhab: "hanbali", nisab_basis: "lowest", hawl_start_date: @today - 150)
    cash(40_000, since: 700)
    gold = weighed_gold(since: 700)
    balance(gold, 200, 0)

    assessment = result
    assert_empty assessment.alerts.select { |alert| alert.key == :fx_missing }
    assert_equal :complete, assessment.status
    held = assessment.monthly.find { |month| month.month == (@today - 250).beginning_of_month }
    assert_nil held.wealth[:combined]
  end

  private
    def assert_not_final(assessment)
      assert_nil assessment.due
      assert_nil assessment.remaining
      assert_nil assessment.early_payment
      assert_not assessment.show_summary?
    end

    def price_alert(assessment)
      assessment.alerts.find { |alert| alert.key == :price_missing }
    end

    def result
      Zakat::Calculator.new(user: @user, profile: @profile.reload, today: @today).result
    end

    def weighed_gold(since:)
      account(OtherAsset, "gold_savings").tap do |gold|
        @profile.account_settings.create!(account: gold, weight_grams: 200, karat: 24)
        balance(gold, since, 1)
      end
    end

    def cash(amount, since:)
      account(Depository, "checking").tap { |a| balance(a, since, amount) }
    end

    def account(type, subtype)
      @family.accounts.create!(owner: @user, name: "#{type} #{subtype} #{SecureRandom.hex(3)}", balance: 0, currency: "USD",
                               accountable: type.new(subtype: subtype))
    end

    def hanbali(**prices)
      @today = Date.new(2025, 6, 30)
      @profile.update!(madhhab: "hanbali", nisab_basis: "lowest", **prices)
    end

    def cash_on(date, amount)
      on(account(Depository, "checking"), date, amount)
    end

    def weighed_on(metal, date)
      setting = metal == :gold ? { weight_grams: 200, karat: 24 } : { weight_grams: 10_000, purity: 1000 }
      account(OtherAsset, "#{metal}_savings").tap do |held|
        @profile.account_settings.create!(account: held, **setting)
        on(held, date, 1)
      end
    end

    def on(account, date, amount)
      Balance.create!(account: account, date: date, currency: account.currency, balance: amount, start_cash_balance: amount)
      account
    end

    def balance(account, days_ago, amount)
      Balance.create!(account: account, date: @today - days_ago, currency: account.currency, balance: amount, start_cash_balance: amount)
    end
end
