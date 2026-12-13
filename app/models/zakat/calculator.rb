# Entry point of the zakat engine (spec §6). Computed on read from daily
# balances, settings and Zakat category payments; nothing is stored.
#
#   Zakat::Calculator.new(user: Current.user).result
class Zakat::Calculator
  CATEGORIES = %i[cash gold silver trade shares].freeze
  METALS = %i[gold silver].freeze
  WINDOW_HIJRI_YEARS = 3
  MONTHS = 12

  attr_reader :user, :profile, :today, :prices

  def initialize(user:, profile: nil, today: Date.current)
    @user = user
    @profile = profile || user.zakat_profile || ZakatProfile.new(user: user)
    @today = today
    @prices = Zakat::MetalPrices.new(@profile)
  end

  def result
    @result ||= begin
      categories = build_categories
      status = Zakat::Result.status_for(categories)
      if status == :complete
        due = categories.filter_map(&:due).sum(0.to_d)
        paid = paid_between(paid_from(categories), today)
        early_payment = categories.select(&:meets_nisab?).sum(0.to_d) { |category| madhhab.rate * category.value_today }
      end

      Zakat::Result.new(
        status: status,
        currency: currency,
        today: today,
        due: due,
        paid: paid,
        remaining: due && [ due - paid, 0 ].max,
        advance_credit: due && [ paid - due, 0 ].max,
        early_payment: early_payment,
        money_nisab: money_nisab,
        debts: debts_today,
        categories: categories,
        line_items: line_items,
        liabilities: liabilities,
        alerts: alerts(categories),
        monthly: status == :complete ? monthly(categories) : []
      )
    end
  end

  # True while the family or one of the user's accounts is syncing: balances
  # (and so the figures) may still change. Entry edits sync the account only.
  def balances_updating?
    user.family.syncing? ||
      Sync.visible.where(syncable_type: "Account", syncable_id: user.finance_accounts.select(:id)).exists?
  end

  private
    def madhhab
      @madhhab ||= Zakat::Madhhab.for(profile.madhhab)
    end

    def currency
      user.family.currency
    end

    def dates
      @dates ||= (Zakat::HijriDate.shift_years(today, -WINDOW_HIJRI_YEARS)..today).to_a
    end

    def converter
      @converter ||= Zakat::CurrencyConverter.new(to: currency, window: dates.first..today)
    end

    # Disabled, draft and pending-deletion accounts are left out; accounts
    # excluded from reports still count, because zakat is not a report.
    def accounts
      @accounts ||= user.finance_accounts.where(status: "active").includes(:accountable).order(:name).to_a
    end

    def settings
      @settings ||= profile.persisted? ? profile.account_settings.index_by(&:account_id) : {}
    end

    def ruling(account)
      @rulings ||= {}
      @rulings[account.id] ||= madhhab.ruling_for(account, settings[account.id], date: today)
    end

    def assets
      accounts.select(&:asset?)
    end

    def members(key)
      assets.select { |account| ruling(account).category == key }
    end

    # --- Prices and nisab ---------------------------------------------------

    def price_per_gram(metal)
      price = prices.price_per_gram(metal)
      rate = price && converter.rate(prices.currency, today)
      price && rate && price.to_d * rate
    end

    def money_nisab
      return @money_nisab if defined?(@money_nisab)

      @money_nisab = madhhab.money_nisab(
        basis: profile.nisab_basis,
        gold_price_per_gram: price_per_gram(:gold),
        silver_price_per_gram: price_per_gram(:silver)
      )
    end

    # --- Daily series -------------------------------------------------------

    # Native-currency balance and flow per account per day, from one query
    # over the window plus one for the last balance before it.
    def native_series
      @native_series ||= begin
        ids = accounts.map(&:id)
        scope = Balance.joins(:account).where(account_id: ids).where("balances.currency = accounts.currency")
        seeds = scope.where(balances: { date: ...dates.first })
          .select("DISTINCT ON (balances.account_id) balances.account_id, balances.end_balance")
          .order("balances.account_id, balances.date DESC")
          .to_a.to_h { |row| [ row.account_id, row.end_balance.to_d ] }
        rows = scope.where(balances: { date: dates.first..today })
          .pluck("balances.account_id", "balances.date", "balances.end_balance", "balances.net_market_flows",
                 "balances.cash_adjustments", "balances.non_cash_adjustments")
          .group_by(&:first)

        accounts.to_h { |account| [ account.id, series_for(rows[account.id] || [], seeds[account.id] || 0.to_d) ] }
      end
    end

    # A day without a row carries the previous balance; before the first row
    # the balance is 0. Money in or out is the change less market moves and
    # balance updates (manual value changes count as market moves).
    def series_for(rows, seed)
      by_date = rows.index_by(&:second)
      previous = seed
      values = []
      flows = []

      dates.each do |date|
        row = by_date[date]
        if row
          balance = row[2].to_d
          flow = balance - previous - row[3].to_d - row[4].to_d - row[5].to_d
          # Across a negative balance only the visible change counts as money.
          flow = [ balance, 0 ].max - [ previous, 0 ].max if balance.negative? || previous.negative?
          flows << flow
          values << balance
          previous = balance
        else
          flows << 0.to_d
          values << previous
        end
      end

      { values: values, flows: flows }
    end

    def fx_rates(account)
      @fx_rates ||= {}
      @fx_rates[account.id] ||= dates.map { |date| converter.rate(account.currency, date) }
    end

    def fx_missing?(account)
      fx_rates(account).last.nil?
    end

    # Percent per day; it only varies for property and vehicles whose intent
    # changed (spec §4.6).
    def percents(account)
      setting = settings[account.id]
      if setting&.intent_changed_on.present?
        dates.map { |date| madhhab.percent_for(account, setting, date) / 100 }
      else
        [ ruling(account).percent / 100 ] * dates.size
      end
    end

    # Value and flow of one account in the family currency, after its percent.
    def money_series(account)
      @money_series ||= {}
      @money_series[account.id] ||= begin
        native = native_series[account.id]
        rates = fx_rates(account)
        pcts = percents(account)

        values = dates.each_index.map do |i|
          rates[i] ? [ native[:values][i], 0 ].max * rates[i] * pcts[i] : 0.to_d
        end
        flows = dates.each_index.map do |i|
          rates[i] ? native[:flows][i] * rates[i] * pcts[i] : 0.to_d
        end
        { values: values, flows: flows }
      end
    end

    # Pure grams per day: the weight from the settings on days the account
    # holds a positive balance, or its money value at today's metal price when
    # no weight was entered.
    def gram_series(account, metal)
      grams = madhhab.pure_grams(account, settings[account.id])
      return native_series[account.id][:values].map { |value| value.positive? ? grams : 0.to_d } if grams

      price = price_per_gram(metal)
      return nil unless price&.positive?

      money_series(account)[:values].map { |value| value / price }
    end

    # Money value per day. Weighed gold and silver are worth their pure grams
    # at the price per gram entered (spec §4.7); everything else, and metal
    # without a weight or a price, is worth its balance.
    def value_series(account)
      @value_series ||= {}
      @value_series[account.id] ||= begin
        metal = ruling(account).category
        grams = METALS.include?(metal) ? madhhab.pure_grams(account, settings[account.id]) : nil
        price = grams && price_per_gram(metal)

        if grams && price
          native_series[account.id][:values].map { |value| value.positive? ? grams * price : 0.to_d }
        else
          money_series(account)[:values]
        end
      end
    end

    def sum_series(series)
      return [ 0.to_d ] * dates.size if series.empty?

      series.transpose.map(&:sum)
    end

    # --- Categories ---------------------------------------------------------

    def build_categories
      return combined_categories if madhhab.combined_nisab?

      CATEGORIES.filter_map do |key|
        members = members(key)
        next if members.empty?

        METALS.include?(key) ? metal_category(key, members) : money_category(key, members)
      end
    end

    def money_category(key, members)
      values = sum_series(members.map { |account| money_series(account)[:values] })
      rule = madhhab.nisab_rule(key)
      flows = sum_series(members.map { |account| money_series(account)[:flows] }) if rule == :every_day && madhhab.lots?

      outcome = Zakat::HawlTracker.new(
        dates: dates, values: values, flows: flows, nisab: money_nisab, rule: rule,
        hawl_start_date: rule == :every_day ? profile.hawl_start_date : nil
      ).outcome

      build_category(key, :money, money_nisab, values.last, values.last, outcome)
    end

    # Gold and silver: nisab in pure grams, zakat on the money value. An
    # account that becomes positive brings new metal (a new lot); one that
    # empties takes from the newest lots; price changes are market moves.
    def metal_category(key, members)
      gram_series = members.map { |account| gram_series(account, key) }
      return price_missing_category(key, members) if gram_series.any?(&:nil?)

      grams = sum_series(gram_series)
      values = sum_series(members.map { |account| value_series(account) })
      flows = sum_series(members.map { |account| metal_flows(value_series(account)) }) if madhhab.lots?
      nisab = madhhab.nisab_grams(key)
      outcome = Zakat::HawlTracker.new(
        dates: dates, values: values, nisab_values: grams, flows: flows, nisab: nisab,
        rule: madhhab.nisab_rule(key), hawl_start_date: profile.hawl_start_date
      ).outcome

      build_category(key, :grams, nisab, grams.last, values.last, outcome)
    end

    def metal_flows(values)
      values.each_with_index.map do |value, index|
        previous = index.zero? ? 0.to_d : values[index - 1]
        if previous <= 0 && value.positive? then value
        elsif previous.positive? && value <= 0 then -previous
        else 0.to_d
        end
      end
    end

    def price_missing_category(key, members)
      value_today = members.sum(0.to_d) { |account| value_series(account).last }
      outcome = Zakat::HawlTracker::Outcome.new(status: :price_missing)
      build_category(key, :grams, madhhab.nisab_grams(key), nil, value_today, outcome)
    end

    # Due is the sum over every completed hawl, each at its value on its due
    # date.
    def build_category(key, unit, nisab, wealth_today, value_today, outcome)
      Zakat::Result::Category.new(
        key: key, unit: unit, nisab: nisab, nisab_rule: madhhab.nisab_rule(key),
        wealth_today: wealth_today, value_today: value_today, status: outcome.status,
        hawl_start: outcome.hawl_start, due_date: outcome.due_date, broke_on: outcome.broke_on,
        lots: outcome.lots, completed: outcome.completed,
        due: outcome.status == :price_missing ? nil : madhhab.rate * outcome.completed.sum(0.to_d, &:amount)
      )
    end

    # --- Combined nisab (Hanbali, hanbali.md §4) ----------------------------

    def zakatable_members
      CATEGORIES.flat_map { |key| members(key) }
    end

    # One card for the combined money (the hawl, lots and amounts), then one
    # card per category showing its share.
    def combined_categories
      members = zakatable_members
      return [] if members.empty?

      [ combined_category(members) ] + CATEGORIES.filter_map do |key|
        category_members = members(key)
        next if category_members.empty?

        combined_share_category(key, category_members)
      end
    end

    # All money-type wealth is pooled: the hawl and the lots run on its total
    # value, and moving value between cash, gold, silver, trade and shares is a
    # transfer, not new money (D-12, D-45). The nisab is checked every day on
    # the parts: gold g / 85 + silver g / 595 + other money / cash nisab (D-13).
    def combined_category(members)
      parts = combined_parts
      return combined_price_missing(members) unless parts

      values = pooled_values
      flows = sum_series(members.map { |account| money_series(account)[:flows] }) if madhhab.lots?
      outcome = Zakat::HawlTracker.new(
        dates: dates, values: values, nisab_values: parts, nisab: 1, flows: flows,
        rule: :every_day, hawl_start_date: profile.hawl_start_date
      ).outcome

      completed = outcome.completed.map { |lot| after_debts(lot, values, parts) }
      @zeroed_by_debts = outcome.completed.zip(completed).any? { |before, after| before.amount.positive? && after.amount.zero? }
      status = if completed.any? { |lot| lot.amount.positive? } then :due
      elsif outcome.lots.any? then :in_hawl
      else :below_nisab
      end

      Zakat::Result::Category.new(
        key: :combined, unit: :parts, nisab: 1.to_d, nisab_rule: :every_day,
        wealth_today: net_parts(parts.last, debts_today), value_today: [ values.last - debts_today, 0 ].max,
        status: status, hawl_start: outcome.hawl_start, due_date: outcome.due_date, broke_on: outcome.broke_on,
        lots: outcome.lots, completed: completed, due: madhhab.rate * completed.sum(0.to_d, &:amount)
      )
    end

    def combined_share_category(key, members)
      value = members.sum(0.to_d) { |account| value_series(account).last }
      metal = METALS.include?(key)
      wealth = if metal
        series = members.map { |account| gram_series(account, key) }
        sum_series(series).last unless series.any?(&:nil?)
      else
        value
      end

      Zakat::Result::Category.new(
        key: key, unit: metal ? :grams : :money, nisab: nil, nisab_rule: :every_day,
        wealth_today: wealth, value_today: value, status: :combined,
        hawl_start: nil, due_date: nil, broke_on: nil, lots: [], completed: [], due: nil
      )
    end

    def combined_price_missing(members)
      Zakat::Result::Category.new(
        key: :combined, unit: :parts, nisab: 1.to_d, nisab_rule: :every_day, wealth_today: nil,
        value_today: members.sum(0.to_d) { |account| value_series(account).last }, status: :price_missing,
        hawl_start: nil, due_date: nil, broke_on: nil, lots: [], completed: [], due: nil
      )
    end

    def pooled_values
      @pooled_values ||= sum_series(zakatable_members.map { |account| value_series(account) })
    end

    # Daily nisab parts, or nil when the cash nisab or a metal's grams cannot
    # be worked out (a price is missing).
    def combined_parts
      return @combined_parts if defined?(@combined_parts)

      @combined_parts = begin
        gold = members(:gold).map { |account| gram_series(account, :gold) }
        silver = members(:silver).map { |account| gram_series(account, :silver) }
        if money_nisab&.positive? && (gold + silver).none?(&:nil?)
          gold_grams = sum_series(gold)
          silver_grams = sum_series(silver)
          money = sum_series(%i[cash trade shares].flat_map { |key| members(key) }.map { |account| money_series(account)[:values] })
          dates.each_index.map do |i|
            madhhab.nisab_parts(gold_grams: gold_grams[i], silver_grams: silver_grams[i], money: money[i], money_nisab: money_nisab)
          end
        end
      end
    end

    # Debts are deducted on the due date, from the combined wealth as a whole
    # (D-08–D-10, Q1, Q2): the lot keeps its share of what is left, and nothing
    # is due if what is left is below the nisab.
    def after_debts(lot, values, parts)
      return lot unless madhhab.deduct_debts?

      index = dates.index(lot.due_date)
      debts = debt_series[index]
      return lot if debts.zero?

      total = values[index]
      left = [ total - debts, 0 ].max
      amount = if total.positive? && net_parts(parts[index], debts) >= 1
        lot.amount * left / total
      else
        0.to_d
      end
      Zakat::Lot.new(start_date: lot.start_date, amount: amount, due_date: lot.due_date)
    end

    def net_parts(parts, debts)
      return parts unless madhhab.deduct_debts? && money_nisab&.positive?

      parts - debts / money_nisab
    end

    # The balance owed on every liability, per day, in the family currency.
    def debt_series
      @debt_series ||= sum_series(accounts.select(&:liability?).map do |account|
        rates = fx_rates(account)
        native_series[account.id][:values].each_with_index.map { |value, i| rates[i] ? [ value, 0 ].max * rates[i] : 0.to_d }
      end)
    end

    def debts_today
      madhhab.deduct_debts? ? debt_series.last : 0.to_d
    end

    # --- Explanation table --------------------------------------------------

    def line_items
      assets.map { |account| line_item(account) }
    end

    def liabilities
      accounts.select(&:liability?).map { |account| line_item(account) }
    end

    def line_item(account)
      ruling = ruling(account)
      balance = native_series[account.id][:values].last
      fx_rate = fx_rates(account).last
      notes = ruling.notes.dup
      notes << :negative_balance if balance.negative? && account.asset?
      notes << :fx_missing if fx_rate.nil?

      Zakat::LineItem.new(
        account: account, balance: balance, currency: account.currency, fx_rate: fx_rate,
        category: ruling.category, rule_key: ruling.rule_key, percent: ruling.percent,
        zakatable_amount: account.asset? ? value_series(account).last : 0.to_d,
        source_key: ruling.source_key, notes: notes.freeze,
        grams: METALS.include?(ruling.category) ? madhhab.pure_grams(account, settings[account.id]) : nil
      )
    end

    # --- Paid ---------------------------------------------------------------

    # Payments count from the start of the earliest hawl still owed or open,
    # or for one Hijri year back when there is none.
    def paid_from(categories)
      starts = categories.flat_map { |category| category.completed.map(&:start_date) + [ category.hawl_start ] }
      starts.compact.min || Zakat::HijriDate.shift_years(today, -1)
    end

    def payments
      @payments ||= begin
        category_ids = user.family.categories.zakat.select(:id)
        Entry.where(account_id: user.finance_accounts.select(:id), entryable_type: "Transaction", excluded: false)
          .where(entryable_id: Transaction.where(category_id: category_ids).select(:id))
          .where(date: dates.first..today)
          .pluck(:date, :amount, :currency)
          .map { |date, amount, entry_currency| [ date, amount.to_d * (converter.rate(entry_currency, date) || 0) ] }
      end
    end

    def paid_between(from, to)
      payments.sum(0.to_d) { |date, amount| date.between?(from, to) ? amount : 0 }
    end

    # --- Alerts and monthly breakdown ---------------------------------------

    def missing_prices(categories)
      metals = categories.filter_map { |category| category.key if category.unit == :grams && category.wealth_today.nil? }
      return metals if money_nisab || categories.all? { |category| category.unit == :grams }

      # A required metal price also satisfies the lowest available basis.
      basis = profile.nisab_basis.to_sym
      return metals if basis == :lowest && metals.any?

      metals | [ basis ]
    end

    def alerts(categories)
      list = []
      if categories.any?(&:price_missing?)
        list << Zakat::Result::Alert.new(key: :price_missing, params: { metals: missing_prices(categories) })
      elsif categories.any? && profile.nisab_basis == "lowest" && money_nisab && METALS.one? { |metal| price_per_gram(metal) }
        list << Zakat::Result::Alert.new(key: :enter_both_prices)
      end
      list << Zakat::Result::Alert.new(key: :below_nisab_after_debts) if @zeroed_by_debts
      categories.each do |category|
        next unless category.broke_on && profile.hawl_start_date

        list << Zakat::Result::Alert.new(key: :hawl_broke, params: { category: category.key, broke_on: category.broke_on, new_start: category.hawl_start })
      end
      line_items.select { |item| item.rule_key == :receivable_insolvent }.each do |item|
        collected = collected_amount(item.account)
        list << Zakat::Result::Alert.new(key: :receivable_collected, params: { account: item.account, amount: collected }) if collected.positive?
      end
      (line_items + liabilities).each do |item|
        list << Zakat::Result::Alert.new(key: :negative_balance, params: { account: item.account }) if item.negative_balance?
        list << Zakat::Result::Alert.new(key: :fx_missing, params: { account: item.account }) if item.notes.include?(:fx_missing)
      end
      list
    end

    # Money collected from an insolvent debtor shows as drops in the
    # receivable's balance over the window (spec §4.7).
    def collected_amount(account)
      values = native_series[account.id][:values]
      drops = values.each_cons(2).sum(0.to_d) { |before, after| [ before - after, 0 ].max }
      drops * (fx_rates(account).last || 0)
    end

    def monthly(categories)
      (0...MONTHS).map { |back| today.beginning_of_month << back }.reverse.map do |month|
        month_end = [ month.end_of_month, today ].min
        index = dates.index(month_end)
        wealth = categories.to_h do |category|
          value = category.key == :combined ? pooled_values[index] : members(category.key).sum(0.to_d) { |account| value_series(account)[index] }
          [ category.key, value ]
        end
        months = month..month.end_of_month
        due = categories.sum(0.to_d) do |category|
          madhhab.rate * category.completed.select { |lot| months.cover?(lot.due_date) }.sum(0.to_d, &:amount)
        end

        Zakat::Result::Month.new(month: month, wealth: wealth, due: due, paid: paid_between(month, month_end))
      end
    end
end
