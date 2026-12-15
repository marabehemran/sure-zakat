require "test_helper"

# Shafi'i: cash and trade goods complete each other's nisab (owner decision,
# 2026-12-15; Islamweb 7609, Dar al-Ifta 19754). Each category still owes zakat
# on its own amount, on its own hawl. Gold at 100 per gram: nisab = 8,500 USD.
class Zakat::ShafiiCashTradeNisabTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:empty)
    @family = @user.family
    @today = Date.current
    @profile = ZakatProfile.create!(user: @user, gold_price_per_gram: 100, silver_price_per_gram: 1)
  end

  test "cash 5,000 and inventory 5,000 held 400 days: 250 due, 125 from each" do
    holding(Depository, "checking", 5000, since: 400)
    holding(OtherAsset, "inventory", 5000, since: 400)

    assessment = result
    assert_equal :complete, assessment.status
    assert_equal 250, assessment.due
    assert_equal 125, assessment.category(:cash).due
    assert_equal 125, assessment.category(:trade).due
    assert_equal [ 5000 ], assessment.category(:cash).completed.map(&:amount), "zakat is on cash's own amount"
    assert_equal [ 5000 ], assessment.category(:trade).completed.map(&:amount), "zakat is on trade's own amount"
  end

  test "cash 5,000 and inventory 3,000: nothing due, 500 short of nisab" do
    holding(Depository, "checking", 5000, since: 400)
    holding(OtherAsset, "inventory", 3000, since: 400)

    assessment = result
    assert_equal 0, assessment.due
    assert_equal :below_nisab, assessment.category(:cash).status
    assert_equal 500, assessment.category(:cash).short_of_nisab
    assert_equal 500, assessment.category(:trade).short_of_nisab
    assert_equal :in_hawl, assessment.category(:trade).status, "trade is only judged at the end of its hawl"
  end

  test "different start dates: each category is due on its own date" do
    holding(Depository, "checking", 9000, since: 700)
    holding(OtherAsset, "inventory", 3000, since: 600)

    assessment = result
    cash = assessment.category(:cash)
    trade = assessment.category(:trade)
    assert_equal [ Zakat::HijriDate.anniversary(@today - 700) ], cash.completed.map(&:due_date)
    assert_equal [ Zakat::HijriDate.anniversary(@today - 600) ], trade.completed.map(&:due_date)
    assert_equal [ 3000 ], trade.completed.map(&:amount), "3,000 alone is below nisab, but cash completes it"
    assert_equal 225 + 75, assessment.due
    assert_not_equal cash.due_date, trade.due_date
  end

  test "combined value dips below nisab mid-year: cash restarts, trade is judged at its own hawl end" do
    holding(Depository, "checking", 5000, since: 400)
    stock = holding(OtherAsset, "inventory", 5000, since: 400)
    balance(stock, 200, 1000)
    balance(stock, 199, 5000)

    assessment = result
    cash = assessment.category(:cash)
    trade = assessment.category(:trade)
    assert_equal @today - 200, cash.broke_on
    assert_equal @today - 199, cash.hawl_start
    assert_equal :in_hawl, cash.status
    assert_equal 0, cash.due
    assert_equal :due, trade.status
    assert_equal [ 5000 ], trade.completed.map(&:amount)
    assert_equal 125, assessment.due
  end

  test "cash that meets nisab alone stays due while a foreign inventory has no rate" do
    holding(Depository, "checking", 10_000, since: 400)
    holding(OtherAsset, "inventory", 5000, since: 400, currency: "EUR")

    assessment = result
    assert_equal :partial, assessment.status
    assert_equal 250, assessment.category(:cash).due
    assert_equal :due, assessment.category(:cash).status
    assert_equal :fx_missing, assessment.category(:trade).status
    assert_equal 250, assessment.partial_due
  end

  test "cash 5,000 with an unrated foreign inventory is unavailable, never zero" do
    holding(Depository, "checking", 5000, since: 400)
    holding(OtherAsset, "inventory", 5000, since: 400, currency: "EUR")

    assessment = result
    cash = assessment.category(:cash)
    assert_equal :fx_missing, cash.status
    assert_nil cash.due
    assert_nil cash.short_of_nisab
    assert_nil assessment.due
    assert_nil assessment.partial_due
    assert_nil assessment.early_payment
    gaps = assessment.alerts.select { |alert| alert.key == :fx_missing }.map { |alert| alert.params[:from] }
    assert_equal [ "EUR" ], gaps.uniq, "the warning names the inventory's currency"
  end

  test "cash below nisab with an unrated foreign inventory held only today is unavailable" do
    holding(Depository, "checking", 5000, since: 100)
    holding(OtherAsset, "inventory", 5000, since: 0, currency: "EUR")

    cash = result.category(:cash)
    assert_equal :fx_missing, cash.status
    assert_nil cash.due
    assert_equal({ from: "EUR", to: "USD", purpose: :balance, first: @today, last: @today },
                 result.alerts.find { |alert| alert.key == :fx_missing }.params)
  end

  test "cash with gold, silver or long-term shares is still checked separately" do
    holding(Depository, "checking", 8100, since: 400)
    gold = holding(OtherAsset, "gold_savings", 4000, since: 400)
    @profile.account_settings.create!(account: gold, weight_grams: 40, karat: 24)
    silver = holding(OtherAsset, "silver_savings", 499, since: 400)
    @profile.account_settings.create!(account: silver, weight_grams: 499, purity: 1000)
    holding(Investment, "brokerage", 4000, since: 400)

    assessment = result
    %i[cash gold silver shares].each do |key|
      assert_equal :below_nisab, assessment.category(key).status, "#{key} keeps its own nisab"
      assert_empty assessment.category(key).nisab_partners
    end
    assert_equal 0, assessment.due
    assert_equal 400, assessment.category(:cash).short_of_nisab
  end

  test "the same cash and trade data under Hanbali gives the same result as before" do
    @profile.update!(madhhab: "hanbali", nisab_basis: "lowest", silver_price_per_gram: 1.2)
    holding(Depository, "checking", 5000, since: 400)
    holding(OtherAsset, "inventory", 5000, since: 400)
    balance(account(CreditCard, nil), 400, 3000)

    assessment = result
    combined = assessment.category(:combined)
    assert_equal 714, assessment.money_nisab
    assert_equal 175, assessment.due, "(10,000 - 3,000 debts) x 2.5%"
    assert_equal 3000, assessment.debts
    assert_equal [ 7000 ], combined.completed.map(&:amount)
    assert_equal :combined, assessment.category(:cash).status
    assert_equal :combined, assessment.category(:trade).status
    assert_nil assessment.category(:cash).due
    assert_equal 175, assessment.early_payment
  end

  test "early payment, the summary and the cards agree on the combined value" do
    holding(Depository, "checking", 5000, since: 100)
    holding(OtherAsset, "inventory", 5000, since: 100)

    assessment = result
    cash = assessment.category(:cash)
    trade = assessment.category(:trade)
    assert_equal 0, assessment.due
    assert_equal :in_hawl, assessment.summary_state
    [ cash, trade ].each do |category|
      assert_equal :in_hawl, category.status
      assert category.meets_nisab?
      assert_equal 0, category.short_of_nisab
      assert_equal 5000, category.wealth_today, "the card shows the category's own amount"
      assert_equal 10_000, category.nisab_wealth
    end
    assert_equal [ :trade ], cash.nisab_partners
    assert_equal [ :cash ], trade.nisab_partners
    assert_equal 250, assessment.early_payment
    assert_equal 250, assessment.next_due_estimate(BigDecimal("0.025"))
  end

  test "empty cash shows no hawl while trade goods meet the nisab, and starts one when cash arrives" do
    holding(OtherAsset, "inventory", 10_000, since: 400)
    checking = holding(Depository, "checking", 0, since: 400)

    assessment = result
    cash = assessment.category(:cash)
    assert_equal :empty, cash.status
    assert_nil cash.hawl_start
    assert_nil cash.due_date
    assert_empty cash.lots
    assert_equal 0, cash.due
    assert_equal 250, assessment.due

    balance(checking, 30, 1000)
    assessment = result
    cash = assessment.category(:cash)
    assert_equal :in_hawl, cash.status
    assert_equal @today - 30, cash.hawl_start
    assert_equal [ @today - 30 ], cash.lots.map(&:start_date)
    assert_equal 250, assessment.due
  end

  private
    def result
      Zakat::Calculator.new(user: @user, profile: @profile.reload, today: @today).result
    end

    def account(type, subtype, currency: "USD")
      @family.accounts.create!(owner: @user, name: "#{type} #{subtype} #{SecureRandom.hex(3)}", balance: 0, currency: currency,
                               accountable: type.new(subtype: subtype))
    end

    def holding(type, subtype, amount, since:, currency: "USD")
      account(type, subtype, currency: currency).tap { |a| balance(a, since, amount) }
    end

    # One balance row `days_ago`; later days carry it forward.
    def balance(account, days_ago, amount)
      Balance.create!(account: account, date: @today - days_ago, currency: account.currency, balance: amount, start_cash_balance: amount)
    end
end
