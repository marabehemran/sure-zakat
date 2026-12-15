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

    def balance(account, days_ago, amount)
      Balance.create!(account: account, date: @today - days_ago, currency: account.currency, balance: amount, start_cash_balance: amount)
    end
end
