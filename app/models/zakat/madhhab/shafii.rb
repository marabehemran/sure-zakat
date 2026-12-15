# Shafi'i zakat rules (docs/zakat/SPEC.md §2–§4). Maps each account to a
# category and a zakatable percent, and holds the nisab constants. It never
# looks at balances: the hawl tracker and calculator do that.
class Zakat::Madhhab::Shafii
  RATE = BigDecimal("0.025")
  GOLD_NISAB_GRAMS = BigDecimal("85")
  SILVER_NISAB_GRAMS = BigDecimal("595")
  DEFAULT_SILVER_PURITY = 999

  CATEGORIES = %i[cash gold silver trade shares].freeze

  DEPOSITORY_HSA = "hsa"

  INVESTMENT_SHARE_LIKE = %w[
    brokerage non-registered mutual_fund indian_stocks indian_equity indian_etf angel
  ].freeze
  INVESTMENT_DEPOSIT_LIKE = %w[
    cash_management fd rd nsc kvp pomis scss g_sec sdl corporate_bond infrastructure_bond tax_free_bond
  ].freeze
  INVESTMENT_GOLD_LIKE = %w[gold gold_etf gold_mf sgb].freeze

  RESIDENTIAL_PROPERTY = %w[
    single_family_home multi_family_home condominium townhouse apartment second_home
  ].freeze

  SOURCES = {
    abu_dawud_1573: "https://sunnah.com/abudawud:1573",
    # al-Jaziri, al-Fiqh ʿala al-Madhahib al-Arbaʿa, vol. 1: debts, jewelry, receivables.
    al_jaziri: [ "https://shamela.ws/book/9849/538", "https://shamela.ws/book/9849/545" ],
    jordan_iftaa_226525: "https://islamqa.org/shafii/darul-iftaa-jordan/226525/sharia-basis-for-nissab-of-gold-and-its-assessment-in-modern-weights/",
    jordan_iftaa_228780: "https://islamqa.org/shafii/darul-iftaa-jordan/228780/paper-currency-takes-the-rulings-of-gold-and-silver/",
    jordan_iftaa_228649: "https://islamqa.org/shafii/darul-iftaa-jordan/228649/zakat-due-on-staff-savings-in-the-staff-provident-fund/",
    jordan_iftaa_228226: "https://islamqa.org/shafii/darul-iftaa-jordan/228226/how-to-pay-the-zakah-on-deposited-funds/",
    jordan_iftaa_226661: "https://islamqa.org/shafii/darul-iftaa-jordan/226661/how-should-the-zakah-of-shares-be-calculated/",
    jordan_iftaa_228671: "https://islamqa.org/shafii/darul-iftaa-jordan/228671/zakah-of-shares-is-based-on-their-kind/",
    jordan_iftaa_226278: "https://islamqa.org/shafii/darul-iftaa-jordan/226278/zakah-of-profits-should-be-calculated-in-a-new-lunar-year/",
    seekersguidance_crypto: "https://seekersguidance.org/answers/halal-and-haram/is-zakat-payable-on-cryptocurrencies/",
    seekersguidance_savings: "https://seekersguidance.org/answers/zakat/how-is-zakat-calculated-on-savings-held-in-banks/",
    seekersguidance_cash_nisab: "https://seekersguidance.org/answers/shafii-fiqh/how-is-zakat-on-wealth-calculated-shaykh-dr-muhammad-abu-bakr-badhib/",
    nzf_fluctuations: "https://nzf.org.uk/knowledge/are-the-fluctuations-in-net-wealth-throughout-the-year-taken-into-consideration-for-zakat-payment/",
    islamweb_7609: "https://www.islamweb.net/ar/fatwa/7609/%D9%83%D9%8A%D9%81%D9%8A%D8%A9-%D8%AA%D9%82%D9%88%D9%8A%D9%85-%D8%B9%D8%B1%D9%88%D8%B6-%D8%A7%D9%84%D8%AA%D8%AC%D8%A7%D8%B1%D8%A9-%D9%81%D9%8A-%D8%A7%D9%84%D9%85%D8%B0%D9%87%D8%A8-%D8%A7%D9%84%D8%B4%D8%A7%D9%81%D8%B9%D9%8A",
    dar_alifta_19754: "https://dar-alifta.org/ar/fatwa/details/19754"
  }.freeze

  # Categories whose value completes each other's nisab. Cash and trade goods
  # do (Islamweb 7609: the Shafi'i valuation of trade goods; Dar al-Ifta
  # 19754, stated as consensus); gold, silver and shares stay separate. Each
  # category still owes zakat only on its own amount, on its own hawl.
  NISAB_PARTNERS = { cash: %i[trade], trade: %i[cash] }.freeze

  def key = "shafii"

  def category_for(account, setting)
    ruling_for(account, setting).category
  end

  def percent_for(account, setting, date)
    ruling_for(account, setting, date: date).percent
  end

  # Cash, gold, silver and shares must stay at or above nisab every day of the
  # hawl (NZF, Shafi'i position); trade goods are judged at the hawl's end only
  # (Jordan Iftaa 226278, citing Tuhfat al-Muhtaj).
  def nisab_rule(category)
    category.to_sym == :trade ? :end_of_hawl : :every_day
  end

  # The other categories whose value counts toward this category's nisab. A
  # madhhab with `combined_nisab?` pools every category instead.
  def nisab_partners(category)
    self.class::NISAB_PARTNERS.fetch(category.to_sym, [])
  end

  # Debts owed by the user are never deducted (al-Jaziri, vol. 1).
  def deduct_debts? = false

  # New money during the hawl starts its own hawl.
  def lots? = true

  # Engine options other madhhabs switch on (SPEC.md §8). Shafi'i keeps each
  # category's hawl and lots separate (only the nisab of cash and trade is
  # shared, see `nisab_partners`), with gold as the cash basis.
  def combined_nisab? = false
  def pooled_lots? = false
  def default_nisab_basis = "gold"
  def nisab_bases = %w[gold silver]

  def rate = RATE

  # Gold and silver nisab in pure grams.
  def nisab_grams(category)
    case category.to_sym
    when :gold then GOLD_NISAB_GRAMS
    when :silver then SILVER_NISAB_GRAMS
    end
  end

  # Money nisab for cash, trade and shares, in the price currency. Nil when the
  # chosen metal's price is missing: the page asks for it instead of guessing.
  def money_nisab(basis:, gold_price_per_gram:, silver_price_per_gram:)
    if basis.to_s == "silver"
      silver_price_per_gram && SILVER_NISAB_GRAMS * silver_price_per_gram.to_d
    else
      gold_price_per_gram && GOLD_NISAB_GRAMS * gold_price_per_gram.to_d
    end
  end

  # Reaching the nisab exactly is enough.
  def meets_nisab?(amount, nisab)
    return false if nisab.nil?

    amount.to_d >= nisab.to_d
  end

  # Pure grams of gold or silver from the weight settings, or nil when the
  # weight (or the karat, for gold) is missing and the money value must be used.
  def pure_grams(account, setting)
    return nil if setting&.weight_grams.blank?

    case category_for(account, setting)
    when :gold
      setting.karat.present? ? setting.weight_grams.to_d * setting.karat / 24 : nil
    when :silver
      setting.weight_grams.to_d * (setting.purity || DEFAULT_SILVER_PURITY) / 1000
    end
  end

  def source_urls(source_key)
    Array(self.class::SOURCES[source_key&.to_sym])
  end

  # The per-account inputs that can change this account's ruling, so the
  # settings form shows only those.
  def setting_fields(account)
    case account.accountable_type
    when "Depository"
      account.subtype == DEPOSITORY_HSA ? %i[withdrawable zakatable_percent] : []
    when "Investment"
      investment_setting_fields(account.subtype)
    when "Property", "Vehicle"
      %i[intent acquisition_method new_intent intent_changed_on]
    when "OtherAsset"
      other_asset_setting_fields(account.subtype)
    else
      []
    end
  end

  def ruling_for(account, setting, date: Date.current)
    case account.accountable_type
    when "Depository" then depository_ruling(account, setting)
    when "Investment" then investment_ruling(account, setting)
    when "Crypto" then ruling(:cash, 100, :crypto_as_currency, :seekersguidance_crypto)
    when "Property" then property_ruling(account, setting, date)
    when "Vehicle" then trade_intent_ruling(setting, date, default: ruling(nil, 0, :vehicle_personal_use, nil))
    when "OtherAsset" then other_asset_ruling(account, setting)
    when "CreditCard", "Loan", "OtherLiability" then ruling(nil, 0, :liability_not_deducted, :al_jaziri)
    else ruling(nil, 0, :unsupported_account, nil)
    end
  end

  private
    def investment_setting_fields(subtype)
      if subtype.blank? || INVESTMENT_SHARE_LIKE.include?(subtype)
        %i[intent company_zakatable_percent]
      elsif INVESTMENT_GOLD_LIKE.include?(subtype)
        %i[weight_grams karat]
      elsif INVESTMENT_DEPOSIT_LIKE.include?(subtype)
        []
      else
        %i[withdrawable zakatable_percent]
      end
    end

    def other_asset_setting_fields(subtype)
      case subtype
      when "gold_savings", "hoarded_jewelry" then %i[weight_grams karat]
      when "silver_savings" then %i[weight_grams purity]
      when "receivable" then %i[debtor_status]
      when "worn_jewelry", "collectibles", "inventory" then []
      else %i[zakatable_percent]
      end
    end

    def ruling(category, percent, rule_key, source_key, notes = [])
      Zakat::Ruling.new(category: category, percent: percent, rule_key: rule_key, source_key: source_key, notes: notes)
    end

    def depository_ruling(account, setting)
      return withdrawable_ruling(setting) if account.subtype == DEPOSITORY_HSA

      source = account.subtype == "cd" ? :jordan_iftaa_228226 : :seekersguidance_savings
      ruling(:cash, 100, :cash_deposit, source)
    end

    def investment_ruling(account, setting)
      subtype = account.subtype

      if subtype.blank? || INVESTMENT_SHARE_LIKE.include?(subtype)
        shares_ruling(setting)
      elsif INVESTMENT_DEPOSIT_LIKE.include?(subtype)
        ruling(:cash, 100, :cash_deposit, :jordan_iftaa_228226)
      elsif INVESTMENT_GOLD_LIKE.include?(subtype)
        ruling(:gold, 100, :gold_market_value, :abu_dawud_1573, weight_notes(setting, :gold))
      else
        # Retirement, pension and other locked accounts: incomplete ownership
        # until the money can be withdrawn (Jordan Iftaa 228649).
        withdrawable_ruling(setting)
      end
    end

    def shares_ruling(setting)
      return ruling(:trade, 100, :shares_for_trade, :jordan_iftaa_226278) if setting&.intent == "trade"

      if setting&.company_zakatable_percent.present?
        ruling(:shares, setting.company_zakatable_percent, :shares_company_percent, :jordan_iftaa_226661)
      else
        ruling(:shares, 100, :shares_long_term, :jordan_iftaa_228671)
      end
    end

    def withdrawable_ruling(setting)
      if setting&.withdrawable
        ruling(:cash, setting.zakatable_percent || 100, :withdrawable_account, :jordan_iftaa_228649)
      else
        ruling(nil, 0, :locked_account, :jordan_iftaa_228649)
      end
    end

    def property_ruling(account, setting, date)
      default_rule = if RESIDENTIAL_PROPERTY.include?(account.subtype)
        :residence
      elsif account.subtype == "agri_land"
        :agricultural_land
      elsif account.subtype.in?(%w[investment_property commercial])
        :rental_property
      else
        :property_personal_use
      end

      trade_intent_ruling(setting, date, default: ruling(nil, 0, default_rule, nil))
    end

    # Property and vehicles (spec §4.6). Only something bought with the intent
    # to trade becomes trade goods; inheritance and gifts are not an exchange.
    def trade_intent_ruling(setting, date, default:)
      intent = setting&.intent

      if intent == "trade"
        return ruling(nil, 0, :trade_intent_without_purchase, nil) unless purchased?(setting)

        if setting.new_intent == "personal" && setting.intent_changed_on.present? && date >= setting.intent_changed_on
          ruling(:trade, 0, :trade_intent_ended, :jordan_iftaa_226278)
        else
          ruling(:trade, 100, :trade_goods, :jordan_iftaa_226278)
        end
      elsif setting&.new_intent == "trade" && setting.intent_changed_on.present?
        ruling(nil, 0, default.rule_key, default.source_key, [ :trade_needs_sale_and_purchase ])
      else
        default
      end
    end

    # A blank acquisition method is read as a purchase, the common case.
    def purchased?(setting)
      setting.acquisition_method.blank? || setting.acquisition_method == "purchase"
    end

    def other_asset_ruling(account, setting)
      case account.subtype
      when "gold_savings"
        ruling(:gold, 100, :gold_savings, :abu_dawud_1573, weight_notes(setting, :gold))
      when "hoarded_jewelry"
        ruling(:gold, 100, :hoarded_jewelry, :al_jaziri, weight_notes(setting, :gold))
      when "silver_savings"
        ruling(:silver, 100, :silver_savings, :abu_dawud_1573, weight_notes(setting, :silver))
      when "worn_jewelry"
        ruling(nil, 0, :worn_jewelry, :al_jaziri)
      when "collectibles"
        ruling(nil, 0, :collectibles, nil)
      when "receivable"
        if setting&.debtor_status == "insolvent"
          ruling(nil, 0, :receivable_insolvent, :al_jaziri, [ :pay_past_years_when_collected ])
        else
          ruling(:cash, 100, :receivable_solvent, :al_jaziri)
        end
      when "inventory"
        ruling(:trade, 100, :trade_inventory, :jordan_iftaa_226278)
      else
        if setting&.zakatable_percent.present?
          ruling(:cash, setting.zakatable_percent, :other_asset_custom_percent, nil)
        else
          ruling(nil, 0, :other_asset_unclassified, nil, [ :pick_asset_type ])
        end
      end
    end

    # Without a weight (and a karat, for gold) the money value stands in for
    # grams, so the nisab check is only approximate.
    def weight_notes(setting, metal)
      complete = setting&.weight_grams.present? && (metal == :silver || setting.karat.present?)
      complete ? [] : [ :add_weight_for_accurate_nisab ]
    end
end
