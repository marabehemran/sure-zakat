require "test_helper"

class Zakat::Madhhab::ShafiiTest < ActiveSupport::TestCase
  setup do
    @rules = Zakat::Madhhab::Shafii.new
  end

  # --- Depository (§4.1) ---

  test "bank accounts are cash at 100%" do
    [ "cash", "checking", "savings", "money_market", "cd", nil ].each do |subtype|
      ruling = rule(account(Depository, subtype))

      assert_equal :cash, ruling.category, "#{subtype.inspect} should be cash"
      assert_equal 100, ruling.percent
    end
  end

  test "a CD cites the deposits fatwa" do
    assert_equal :jordan_iftaa_228226, rule(account(Depository, "cd")).source_key
  end

  test "HSA is exempt unless withdrawable" do
    [ account(Depository, "hsa"), account(Investment, "hsa") ].each do |hsa|
      assert_nil rule(hsa).category
      assert_equal :locked_account, rule(hsa).rule_key

      assert_equal [ :cash, 100 ], category_and_percent(hsa, setting(withdrawable: true))
      assert_equal [ :cash, 60 ], category_and_percent(hsa, setting(withdrawable: true, zakatable_percent: 60))
    end
  end

  # --- Investment (§4.2 plus the user's mapping by nature) ---

  test "locked retirement and education accounts are exempt by default" do
    %w[401k roth_401k 403b 457b tsp ira roth_ira sep_ira simple_ira isa lisa sipp workplace_pension_uk
       tfsa rrsp fhsa rdsp dpsp prpp lira rrif lif lrif prif rlif 529_plan resp ugma utma
       super smsf pension retirement].each do |subtype|
      ruling = rule(account(Investment, subtype))

      assert_nil ruling.category, "#{subtype} should be exempt"
      assert_not ruling.zakatable?
      assert_equal :jordan_iftaa_228649, ruling.source_key
    end
  end

  test "withdrawable retirement is cash at the zakatable percent" do
    ira = account(Investment, "ira")

    assert_equal [ :cash, 100 ], category_and_percent(ira, setting(withdrawable: true))
    assert_equal [ :cash, 70 ], category_and_percent(ira, setting(withdrawable: true, zakatable_percent: 70))
    assert_nil rule(ira, setting(withdrawable: false, zakatable_percent: 70)).category
  end

  test "brokerage and share-like investments are long-term shares at 100% by default" do
    [ "brokerage", "mutual_fund", "non-registered", "indian_stocks", "indian_etf", nil ].each do |subtype|
      assert_equal [ :shares, 100 ], category_and_percent(account(Investment, subtype)), "#{subtype.inspect} should be shares"
    end
  end

  test "long-term shares use the company zakatable percent when set" do
    ruling = rule(account(Investment, "brokerage"), setting(intent: "long_term", company_zakatable_percent: 12.5))

    assert_equal :shares, ruling.category
    assert_equal BigDecimal("12.5"), ruling.percent
    assert_equal :jordan_iftaa_226661, ruling.source_key
  end

  test "brokerage held for trading is trade goods" do
    assert_equal [ :trade, 100 ], category_and_percent(account(Investment, "brokerage"), setting(intent: "trade"))
  end

  test "deposit-like investments are cash and gold-like ones are gold" do
    %w[cash_management fd rd g_sec corporate_bond tax_free_bond].each do |subtype|
      assert_equal [ :cash, 100 ], category_and_percent(account(Investment, subtype)), "#{subtype} should be cash"
    end

    %w[gold gold_etf gold_mf sgb].each do |subtype|
      assert_equal [ :gold, 100 ], category_and_percent(account(Investment, subtype)), "#{subtype} should be gold"
    end
  end

  # --- Crypto (§4.3) ---

  test "crypto is cash at 100%" do
    [ "wallet", "exchange", nil ].each do |subtype|
      ruling = rule(account(Crypto, subtype))

      assert_equal [ :cash, 100 ], [ ruling.category, ruling.percent ]
      assert_equal :seekersguidance_crypto, ruling.source_key
    end
  end

  # --- Property and vehicles (§4.4–§4.6) ---

  test "homes, rental property, farm land and personal cars are exempt" do
    %w[single_family_home apartment second_home investment_property commercial agri_land plot].each do |subtype|
      assert_nil rule(account(Property, subtype)).category, "#{subtype} should be exempt"
    end

    assert_equal :rental_property, rule(account(Property, "investment_property")).rule_key
    assert_equal :vehicle_personal_use, rule(account(Vehicle, nil)).rule_key
    assert_nil rule(account(Vehicle, nil), setting(intent: "personal", acquisition_method: "purchase")).category
  end

  test "land or a car bought for trade is trade goods" do
    [ account(Property, "plot"), account(Vehicle, nil) ].each do |asset|
      assert_equal [ :trade, 100 ], category_and_percent(asset, setting(intent: "trade", acquisition_method: "purchase"))
      assert_equal [ :trade, 100 ], category_and_percent(asset, setting(intent: "trade"))
    end
  end

  test "inherited or gifted assets are exempt even with trade intent" do
    %w[inheritance gift].each do |method|
      ruling = rule(account(Property, "plot"), setting(intent: "trade", acquisition_method: method))

      assert_nil ruling.category
      assert_equal :trade_intent_without_purchase, ruling.rule_key
    end
  end

  test "trade to personal stops zakat from the change date" do
    land = account(Property, "plot")
    changed = setting(intent: "trade", acquisition_method: "purchase", new_intent: "personal", intent_changed_on: Date.new(2026, 6, 1))

    assert_equal 100, @rules.percent_for(land, changed, Date.new(2026, 5, 31))
    assert_equal 0, @rules.percent_for(land, changed, Date.new(2026, 6, 1))
    assert_equal 0, @rules.percent_for(land, changed, Date.new(2026, 12, 1))
    assert_equal :trade, @rules.category_for(land, changed)
  end

  test "personal to trade stays exempt with a note" do
    car = account(Vehicle, nil)
    ruling = rule(car, setting(intent: "personal", new_intent: "trade", intent_changed_on: Date.new(2026, 6, 1)), date: Date.new(2026, 12, 1))

    assert_nil ruling.category
    assert_includes ruling.notes, :trade_needs_sale_and_purchase
  end

  # --- OtherAsset (§4.7) ---

  test "worn jewelry and collectibles are exempt" do
    assert_nil rule(account(OtherAsset, "worn_jewelry")).category
    assert_equal :worn_jewelry, rule(account(OtherAsset, "worn_jewelry")).rule_key
    assert_nil rule(account(OtherAsset, "worn_jewelry"), setting(weight_grams: 200, karat: 21)).category
    assert_nil rule(account(OtherAsset, "collectibles")).category
  end

  test "stored jewelry and gold savings are gold, silver savings is silver, inventory is trade" do
    assert_equal [ :gold, 100 ], category_and_percent(account(OtherAsset, "hoarded_jewelry"))
    assert_equal [ :gold, 100 ], category_and_percent(account(OtherAsset, "gold_savings"))
    assert_equal [ :silver, 100 ], category_and_percent(account(OtherAsset, "silver_savings"))
    assert_equal [ :trade, 100 ], category_and_percent(account(OtherAsset, "inventory"))
  end

  test "receivable from a solvent debtor counts, insolvent does not" do
    receivable = account(OtherAsset, "receivable")

    assert_equal [ :cash, 100 ], category_and_percent(receivable)
    assert_equal [ :cash, 100 ], category_and_percent(receivable, setting(debtor_status: "solvent"))

    insolvent = rule(receivable, setting(debtor_status: "insolvent"))
    assert_nil insolvent.category
    assert_includes insolvent.notes, :pay_past_years_when_collected
  end

  test "an other asset with no type is exempt until a percent is set" do
    untyped = account(OtherAsset, nil)

    assert_nil rule(untyped).category
    assert_includes rule(untyped).notes, :pick_asset_type
    assert_equal [ :cash, 40 ], category_and_percent(untyped, setting(zakatable_percent: 40))
  end

  # --- Liabilities (§4.8) ---

  test "debts are shown but never deducted" do
    assert_not @rules.deduct_debts?

    [ account(CreditCard, nil), account(Loan, "mortgage"), account(Loan, "student"), account(OtherLiability, nil) ].each do |debt|
      ruling = rule(debt)

      assert_nil ruling.category
      assert_equal :liability_not_deducted, ruling.rule_key
      assert_equal :al_jaziri, ruling.source_key
    end
  end

  # --- Weight (§4.7) ---

  test "pure gold grams follow the karat" do
    jewelry = account(OtherAsset, "hoarded_jewelry")

    assert_equal BigDecimal("87.5"), @rules.pure_grams(jewelry, setting(weight_grams: 100, karat: 21))
    assert_equal BigDecimal("100"), @rules.pure_grams(jewelry, setting(weight_grams: 100, karat: 24))
    assert_equal BigDecimal("58.333"), @rules.pure_grams(jewelry, setting(weight_grams: 100, karat: 14)).round(3)
  end

  test "100 g of 21k gold is above the 85 g nisab" do
    grams = @rules.pure_grams(account(OtherAsset, "gold_savings"), setting(weight_grams: 100, karat: 21))

    assert @rules.meets_nisab?(grams, @rules.nisab_grams(:gold))
  end

  test "pure silver grams follow the purity, 999 by default" do
    silver = account(OtherAsset, "silver_savings")

    assert_equal BigDecimal("925"), @rules.pure_grams(silver, setting(weight_grams: 1000, purity: 925))
    assert_equal BigDecimal("999"), @rules.pure_grams(silver, setting(weight_grams: 1000))
  end

  test "missing weight or karat falls back to money value with a note" do
    gold = account(OtherAsset, "gold_savings")

    assert_nil @rules.pure_grams(gold, nil)
    assert_nil @rules.pure_grams(gold, setting(weight_grams: 100))
    assert_includes rule(gold).notes, :add_weight_for_accurate_nisab
    assert_includes rule(gold, setting(weight_grams: 100)).notes, :add_weight_for_accurate_nisab
    assert_empty rule(gold, setting(weight_grams: 100, karat: 22)).notes
  end

  test "pure grams are nil for accounts that are not gold or silver" do
    assert_nil @rules.pure_grams(account(OtherAsset, "worn_jewelry"), setting(weight_grams: 100, karat: 21))
  end

  # --- Nisab (§2, §6.2) ---

  test "metal nisab is 85 g of gold and 595 g of silver" do
    assert_equal 85, @rules.nisab_grams(:gold)
    assert_equal 595, @rules.nisab_grams(:silver)
    assert_nil @rules.nisab_grams(:cash)
  end

  test "money nisab uses gold by default and silver when chosen" do
    assert_equal BigDecimal("8500"), @rules.money_nisab(basis: "gold", gold_price_per_gram: 100, silver_price_per_gram: 1.2)
    assert_equal BigDecimal("714"), @rules.money_nisab(basis: "silver", gold_price_per_gram: 100, silver_price_per_gram: BigDecimal("1.2"))
  end

  test "money nisab is missing when the chosen metal price is missing" do
    assert_nil @rules.money_nisab(basis: "gold", gold_price_per_gram: nil, silver_price_per_gram: 1.2)
    assert_nil @rules.money_nisab(basis: "silver", gold_price_per_gram: 100, silver_price_per_gram: nil)
  end

  test "nisab boundary: exactly at nisab counts, one cent below does not" do
    nisab = BigDecimal("8500")

    assert @rules.meets_nisab?(BigDecimal("8500"), nisab)
    assert @rules.meets_nisab?(BigDecimal("8500.01"), nisab)
    assert_not @rules.meets_nisab?(BigDecimal("8499.99"), nisab)
    assert_not @rules.meets_nisab?(0, nisab)
    assert_not @rules.meets_nisab?(BigDecimal("1000000"), nil)
  end

  test "nisab is checked every day except for trade goods, which are checked at the end of the hawl" do
    %i[cash gold silver shares].each do |category|
      assert_equal :every_day, @rules.nisab_rule(category), "#{category} must hold nisab every day"
    end

    assert_equal :end_of_hawl, @rules.nisab_rule(:trade)
    assert_equal :end_of_hawl, @rules.nisab_rule("trade")
  end

  test "cash and trade goods complete each other's nisab; gold, silver and shares stay separate" do
    assert_equal [ :trade ], @rules.nisab_partners(:cash)
    assert_equal [ :cash ], @rules.nisab_partners("trade")
    %i[gold silver shares].each do |category|
      assert_empty @rules.nisab_partners(category), "#{category} keeps its own nisab"
    end
    assert @rules.source_urls(:islamweb_7609).first.start_with?("https://www.islamweb.net/ar/fatwa/7609/")
    assert_includes @rules.source_urls(:dar_alifta_19754), "https://dar-alifta.org/ar/fatwa/details/19754"
  end

  test "rate is 2.5% and new money gets its own hawl" do
    assert_equal BigDecimal("0.025"), @rules.rate
    assert @rules.lots?
  end

  test "every source key used by a ruling has a link" do
    used = [
      account(Depository, "cd"), account(Depository, "checking"), account(Investment, "ira"),
      account(Investment, "brokerage"), account(Crypto, "wallet"), account(OtherAsset, "worn_jewelry"),
      account(CreditCard, nil), account(OtherAsset, "inventory")
    ].map { |a| rule(a).source_key }.compact

    used.each { |key| assert Zakat::Madhhab::Shafii::SOURCES.key?(key), "missing link for #{key}" }
  end

  private
    def account(accountable_class, subtype)
      Account.new(accountable: accountable_class.new(subtype: subtype), currency: "USD", balance: 0)
    end

    def setting(**attributes)
      ZakatAccountSetting.new(**attributes)
    end

    def rule(account, setting = nil, date: Date.current)
      @rules.ruling_for(account, setting, date: date)
    end

    def category_and_percent(account, setting = nil)
      ruling = rule(account, setting)
      [ ruling.category, ruling.percent ]
    end
end
