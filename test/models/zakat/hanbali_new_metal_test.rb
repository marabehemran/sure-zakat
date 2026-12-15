require "test_helper"

# Hanbali pools money and metal in one hawl (hanbali.md §4). Weighed gold and
# silver are worth pure grams x price, while their balance is only a book
# value. On the day such an account goes from zero to positive:
# - with no net outflow from cash, trade and shares that day, the metal came
#   from outside and is a new lot at its weighed value;
# - with a net outflow, it is read as a purchase: the book flow is kept and the
#   difference is a market move shared by the existing lots.
#
# Prices: gold 100 and silver 2 per gram, so 200 g of gold and 10,000 g of
# silver are both worth 20,000. Cash 40,000 held since 400 days ago completes
# its hawl about 46 days ago; the metal arrives 100 days ago.
class Zakat::HanbaliNewMetalTest < ActiveSupport::TestCase
  METALS = {
    gold: { subtype: "gold_savings", grams: ->(value) { { weight_grams: value / 100, karat: 24 } } },
    silver: { subtype: "silver_savings", grams: ->(value) { { weight_grams: value / 2, purity: 1000 } } }
  }.freeze

  setup do
    @user = users(:empty)
    @family = @user.family
    @today = Date.current
    @profile = ZakatProfile.create!(user: @user, madhhab: "hanbali", gold_price_per_gram: 100, silver_price_per_gram: 2)
  end

  METALS.each_key do |metal|
    test "independent #{metal} worth 20,000 with a book balance of 1 is a new lot" do
      cash(40_000, since: 400)
      metal_account(metal, balance: 1, value: 20_000, since: 100)

      assert_equal 1000, result.due
      assert_new_lot(@today - 100, 20_000)
    end

    test "independent #{metal} worth 20,000 with a book balance of 15,000 is a new lot" do
      cash(40_000, since: 400)
      metal_account(metal, balance: 15_000, value: 20_000, since: 100)

      assert_equal 1000, result.due
      assert_new_lot(@today - 100, 20_000)
    end

    test "independent #{metal} whose book balance equals its value stays a new lot" do
      cash(40_000, since: 400)
      metal_account(metal, balance: 20_000, value: 20_000, since: 100)

      assert_equal 1000, result.due
      assert_new_lot(@today - 100, 20_000)
    end

    test "#{metal} bought with 20,000 cash and now worth 22,000 keeps the cash hawl" do
      checking = cash(40_000, since: 400)
      balance(checking, 100, 20_000)
      metal_account(metal, balance: 20_000, value: 22_000, since: 100)

      assert_equal 1050, result.due
      assert_equal [ renewed_cash ], result.category(:combined).lots.map(&:start_date)
    end

    test "#{metal} bought with 20,000 cash and now worth 18,000 keeps the cash hawl" do
      checking = cash(40_000, since: 400)
      balance(checking, 100, 20_000)
      metal_account(metal, balance: 20_000, value: 18_000, since: 100)

      assert_equal 950, result.due
    end

    test "#{metal} bought with 20,000 cash with a book balance of 1 keeps the cash hawl" do
      checking = cash(40_000, since: 400)
      balance(checking, 100, 20_000)
      metal_account(metal, balance: 1, value: 22_000, since: 100)

      assert_equal 1050, result.due
    end

    test "independent #{metal} completes its own hawl on its own date" do
      cash(40_000, since: 400)
      metal_account(metal, balance: 1, value: 20_000, since: 380)

      combined = result.category(:combined)
      assert_equal [ @today - 400, @today - 380 ], combined.completed.map(&:start_date)
      assert_equal [ 40_000, 20_000 ], combined.completed.map(&:amount)
      assert_equal 1500, result.due
    end

    test "the same independent #{metal} under Shafi'i is unchanged" do
      @profile.update!(madhhab: "shafii", nisab_basis: "gold")
      cash(40_000, since: 400)
      metal_account(metal, balance: 1, value: 20_000, since: 100)

      assert_equal 1000, result.due
      assert_equal 1000, result.category(:cash).due
      assert_equal 0, result.category(metal).due
      assert_equal [ @today - 100 ], result.category(metal).lots.map(&:start_date)
    end
  end

  # Gold held since 450 days ago and cash since 400 have each completed a hawl
  # (about 96 and 46 days ago). Twenty days ago the gold was exchanged for
  # silver of equal value: the same wealth, so no new lot starts that day.
  { "balances equal to the values" => 20_000, "symbolic balances of 1" => 1 }.each do |label, book|
    test "gold exchanged for silver of equal value with #{label} is the same wealth" do
      cash(40_000, since: 400)
      gold = metal_account(:gold, balance: book, value: 20_000, since: 450)
      balance(gold, 20, 0)
      metal_account(:silver, balance: book, value: 20_000, since: 20)

      combined = result.category(:combined)
      assert_equal 60_000, combined.value_today
      assert_equal [ renewed_gold, renewed_cash ], combined.lots.map(&:start_date)
      assert_equal 60_000, combined.lots.sum(&:amount)
      assert_equal 1500, result.due
    end
  end

  # Weighed metal leaves the pool at its weighed value, and a balance edit with
  # the same weight is not money (DECISIONS H12).
  METALS.each_key do |metal|
    [ 1, 15_000 ].each do |book|
      test "#{metal} with book #{book} given away leaves at its weighed value" do
        cash(40_000, since: 400)
        given = metal_account(metal, balance: book, value: 20_000, since: 100)
        balance(given, 50, 0)

        lots = result.category(:combined).lots
        assert_equal 1000, result.due
        assert_equal [ renewed_cash ], lots.map(&:start_date)
        assert_equal [ 40_000 ], lots.map(&:amount)
      end

      test "#{metal} with book #{book} sold for 20,000 cash is the same wealth" do
        checking = cash(40_000, since: 400)
        sold = metal_account(metal, balance: book, value: 20_000, since: 400)
        balance(sold, 60, 0)
        balance(checking, 60, 60_000)

        lots = result.category(:combined).lots
        assert_equal 1500, result.due
        assert_equal [ renewed_cash ], lots.map(&:start_date)
        assert_equal [ 60_000 ], lots.map(&:amount)
      end
    end

    test "#{metal}: a book balance edit with the same weight is not money" do
      cash(40_000, since: 400)
      held = metal_account(metal, balance: 1, value: 20_000, since: 100)
      balance(held, 60, 20_001)

      lots = result.category(:combined).lots
      assert_equal 1000, result.due
      assert_equal [ renewed_cash, @today - 100 ], lots.map(&:start_date)
      assert_equal [ 40_000, 20_000 ], lots.map(&:amount)
    end
  end

  test "silver from outside while older gold stays held opens its own lot" do
    cash(40_000, since: 400)
    metal_account(:gold, balance: 1, value: 20_000, since: 450)
    metal_account(:silver, balance: 1, value: 20_000, since: 20)

    lots = result.category(:combined).lots
    assert_equal [ renewed_gold, renewed_cash, @today - 20 ], lots.map(&:start_date)
    assert_equal [ 20_000, 40_000, 20_000 ], lots.map(&:amount)
  end

  test "unweighed gold still uses its book flow" do
    cash(40_000, since: 400)
    gold = account(OtherAsset, "gold_savings")
    balance(gold, 100, 20_000)

    assert_equal 1000, result.due
    assert_new_lot(@today - 100, 20_000)
  end

  private
    def result
      Zakat::Calculator.new(user: @user, profile: @profile.reload, today: @today).result
    end

    def assert_new_lot(start, amount)
      lots = result.category(:combined).lots
      assert_equal [ renewed_cash, start ], lots.map(&:start_date)
      assert_equal amount, lots.last.amount
    end

    # The cash lot renews on its first anniversary.
    def renewed_cash
      Zakat::HijriDate.anniversary(@today - 400)
    end

    def renewed_gold
      Zakat::HijriDate.anniversary(@today - 450)
    end

    def account(type, subtype)
      @family.accounts.create!(owner: @user, name: "#{type} #{subtype} #{SecureRandom.hex(3)}", balance: 0, currency: "USD",
                               accountable: type.new(subtype: subtype))
    end

    def cash(amount, since:)
      account(Depository, "checking").tap { |a| balance(a, since, amount) }
    end

    def metal_account(metal, balance:, value:, since:)
      spec = METALS.fetch(metal)
      account(OtherAsset, spec[:subtype]).tap do |a|
        @profile.account_settings.create!(account: a, **spec[:grams].call(value))
        balance(a, since, balance)
      end
    end

    def balance(account, days_ago, amount)
      Balance.create!(account: account, date: @today - days_ago, currency: account.currency, balance: amount, start_cash_balance: amount)
    end
end
