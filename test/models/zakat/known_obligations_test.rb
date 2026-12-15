require "test_helper"

# A gap (a missing exchange rate) makes a category's total unavailable, but
# hawls completed strictly before the gap stay owed and stay known. They are
# reported separately as `known_due` and in the "subtotal, before payments",
# never as the final total.
#
# Cash 40,000 USD held for 800 days completes two hawls (about 446 and 92 days
# ago): 2,000 in all. A EUR account has no EUR rate, so its balance is unknown
# from the day it starts.
class Zakat::KnownObligationsTest < ActiveSupport::TestCase
  setup do
    @user = users(:empty)
    @family = @user.family
    @today = Date.current
    @profile = ZakatProfile.create!(user: @user, gold_price_per_gram: 100, silver_price_per_gram: 1.2)
    @first, @second = [ 1, 2 ].map { |year| Zakat::HijriDate.shift_years(@today - 800, year) }
  end

  %w[shafii hanbali].each do |madhhab|
    test "#{madhhab}: a gap 10 days ago keeps both completed hawls as a known part" do
      use(madhhab)
      holding(40_000, since: 800)
      assert_equal 2000, result.due, "both hawls are known without the EUR account"

      holding(1000, since: 10, currency: "EUR")
      assessment = result
      category = assessment.category(key)
      assert_equal :partial, assessment.status
      assert_equal :fx_missing, category.status
      assert_nil category.due
      assert_equal 2000, category.known_due
      assert_equal [ @first, @second ], category.completed.map(&:due_date)
      assert_equal 2000, assessment.partial_due
      assert_not_falsely_exact(assessment)
    end

    test "#{madhhab}: a gap before any completed hawl leaves nothing known" do
      use(madhhab)
      holding(40_000, since: 800)
      holding(1000, since: 500, currency: "EUR")

      assessment = result
      assert_equal :incomplete, assessment.status
      assert_nil assessment.category(key).known_due
      assert_empty assessment.category(key).completed
      assert_nil assessment.partial_due
      assert_not_falsely_exact(assessment)
    end

    test "#{madhhab}: a gap between two anniversaries keeps only the first hawl" do
      use(madhhab)
      holding(40_000, since: 800)
      holding(1000, since: 200, currency: "EUR")

      assessment = result
      category = assessment.category(key)
      assert_equal :partial, assessment.status
      assert_equal [ @first ], category.completed.map(&:due_date)
      assert_equal 1000, category.known_due
      assert_equal 1000, assessment.partial_due
      assert_not_falsely_exact(assessment)
    end

    test "#{madhhab}: the full total returns once the rate appears" do
      use(madhhab)
      holding(40_000, since: 800)
      holding(1000, since: 10, currency: "EUR")
      assert_equal :partial, result.status

      ExchangeRate.create!(from_currency: "EUR", to_currency: "USD", date: @today - 900, rate: 1.1)
      assessment = result
      assert_equal :complete, assessment.status
      assert_equal 2000, assessment.due
      assert_nil assessment.partial_due
      assert_nil assessment.category(key).known_due
    end
  end

  test "shafii trade: a gap on the second anniversary keeps the first" do
    holding(40_000, since: 800, type: OtherAsset, subtype: "inventory")
    holding(1000, since: 200, currency: "EUR", type: OtherAsset, subtype: "inventory")

    assessment = result
    trade = assessment.category(:trade)
    assert_equal :partial, assessment.status
    assert_equal :fx_missing, trade.status
    assert_equal [ @first ], trade.completed.map(&:due_date)
    assert_equal 1000, trade.known_due
    assert_equal 1000, assessment.partial_due
    assert_not_falsely_exact(assessment)
  end

  test "shafii: a known category and a known part of an unavailable one add up once" do
    holding(40_000, since: 800)
    holding(1000, since: 10, currency: "EUR")
    holding(10_000, since: 400, type: OtherAsset, subtype: "inventory")

    assessment = result
    assert_equal 250, assessment.category(:trade).due
    assert_equal 2250, assessment.partial_due
  end

  test "hanbali: a completed hawl counts only if its debts are known on its due date" do
    use("hanbali")
    holding(40_000, since: 800)
    loan = holding(1000, since: 500, currency: "EUR", type: Loan, subtype: nil)
    Balance.create!(account: loan, currency: "EUR", date: @today - 300, balance: 0, start_cash_balance: 0)

    assessment = result
    combined = assessment.category(:combined)
    assert_equal :partial, assessment.status
    assert_equal :fx_missing, combined.status
    assert_equal [ @second ], combined.completed.map(&:due_date), "the first hawl's debt has no rate"
    assert_equal 1000, combined.known_due
    assert_equal 1000, assessment.partial_due
  end

  test "hanbali: the combined explanatory rows never add to the known part" do
    use("hanbali")
    holding(40_000, since: 800)
    holding(1000, since: 10, currency: "EUR")

    assessment = result
    shares = assessment.categories.select { |category| category.status == :combined }
    assert_equal [ :cash ], shares.map(&:key)
    assert shares.all? { |category| category.due.nil? && category.known_due.nil? }
    assert_equal 2000, assessment.partial_due
  end

  private
    def use(madhhab)
      @profile.update!(madhhab: madhhab, nisab_basis: madhhab == "hanbali" ? "lowest" : "gold")
    end

    def key
      @profile.madhhab == "hanbali" ? :combined : :cash
    end

    # The final total and everything derived from it stay unknown.
    def assert_not_falsely_exact(assessment)
      assert_nil assessment.due
      assert_nil assessment.paid
      assert_nil assessment.remaining
      assert_nil assessment.advance_credit
      assert_nil assessment.early_payment
      assert_nil assessment.nearest_due_date
      assert_not assessment.show_summary?
      assert_empty assessment.monthly
    end

    def result
      Zakat::Calculator.new(user: @user, profile: @profile.reload, today: @today).result
    end

    def holding(amount, since:, currency: "USD", type: Depository, subtype: "checking")
      account = @family.accounts.create!(owner: @user, name: "#{currency} #{type} #{SecureRandom.hex(3)}", balance: 0,
                                         currency: currency, accountable: type.new(subtype: subtype))
      Balance.create!(account: account, currency: currency, date: @today - since, balance: amount, start_cash_balance: amount)
      account
    end
end
