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
        paid = payments.total(paid_from(categories)..today)
        breakdown = monthly(categories)
        status = :partial if converter.gaps.any?
      end

      Zakat::Result.new(
        status: status,
        currency: currency,
        today: today,
        due: due,
        paid: paid,
        remaining: paid && [ due - paid, 0 ].max,
        advance_credit: paid && [ paid - due, 0 ].max,
        early_payment: early_payment(categories),
        money_nisab: money_nisab,
        debts: debts_today,
        categories: categories,
        line_items: line_items,
        liabilities: liabilities,
        alerts: alerts(categories),
        monthly: breakdown || []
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
    def early_payment(categories)
      assessments = categories.reject { |category| category.status == :combined }
      return if assessments.empty? || assessments.any? { |category| !category.nisab || !category.nisab_wealth || !category.value_today }

      assessments.select(&:meets_nisab?).sum(0.to_d) { |category| madhhab.rate * category.value_today }
    end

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
      converter.convert(price.to_d, prices.currency, today) if price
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
        pcts = percents(account)

        values = dates.each_index.map do |i|
          converter.convert([ native[:values][i], 0 ].max * pcts[i], account.currency, dates[i])
        end
        flows = dates.each_index.map do |i|
          converter.convert(native[:flows][i] * pcts[i], account.currency, dates[i])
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

      money_series(account)[:values].map { |value| value && value / price }
    end

    # Money value per day. Weighed gold and silver are worth their pure grams
    # at the price per gram entered (spec §4.7), and their value is unknown
    # without that price: the balance is only a book value. Everything else,
    # and metal without a weight, is worth its balance.
    def value_series(account)
      @value_series ||= {}
      @value_series[account.id] ||= if weighed_metal?(account)
        metal = ruling(account).category
        grams = madhhab.pure_grams(account, settings[account.id])
        price = price_per_gram(metal)
        native_series[account.id][:values].map { |value| value.positive? ? (price && grams * price) : 0.to_d }
      else
        money_series(account)[:values]
      end
    end

    def weighed_metal?(account)
      METALS.include?(ruling(account).category) && !madhhab.pure_grams(account, settings[account.id]).nil?
    end

    # A weighed account held in the window whose metal has no price: its value
    # cannot be known, so its assessment needs the price (DECISIONS T35).
    def price_needed?(account)
      weighed_metal?(account) && prices.price_per_gram(ruling(account).category).nil? &&
        native_series[account.id][:values].any?(&:positive?)
    end

    def unpriced_metals
      METALS.select { |metal| members(metal).any? { |account| price_needed?(account) } }
    end

    def sum_series(series)
      return [ 0.to_d ] * dates.size if series.empty?

      series.transpose.map { |amounts| sum_known(amounts) }
    end

    def sum_known(amounts)
      amounts.sum(0.to_d) unless amounts.include?(nil)
    end

    # The tracker decides which days and flows mattered. Attribute a blocked
    # assessment to the contributing currencies, including the uncovered span.
    def check_coverage(outcome, members)
      index = outcome.missing_index
      return unless index

      if outcome.status != :fx_missing
        members.each do |account|
          converter.record_gap(account.currency, today, :inventory) if value_series(account).last.nil?
        end
      elsif members.any? { |account| value_series(account)[index].nil? }
        members.each do |account|
          values = value_series(account)
          (index...dates.size).each do |i|
            converter.record_gap(account.currency, dates[i], :balance) if values[i].nil?
          end
        end
      else
        members.each do |account|
          converter.record_gap(account.currency, dates[index], :flow) if money_series(account)[:flows][index].nil?
        end
      end
    end

    def missing_price_status(metals)
      return :price_missing unless metals.any? { |metal| prices.price_per_gram(metal) && !price_per_gram(metal) }

      converter.record_gap(prices.currency, today, :metal)
      :fx_missing
    end

    def basis_metals
      profile.nisab_basis == "lowest" ? METALS : [ profile.nisab_basis.to_sym ]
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

    # Each category keeps its own hawl, lots and amount. The nisab check also
    # counts the categories the madhhab joins to it (Shafi'i cash and trade).
    def money_category(key, members)
      values = sum_series(members.map { |account| money_series(account)[:values] })
      rule = madhhab.nisab_rule(key)
      flows = sum_series(members.map { |account| money_series(account)[:flows] }) if rule == :every_day && madhhab.lots?
      partner_keys = madhhab.nisab_partners(key).select { |partner| members(partner).any? }
      partners = partner_keys.flat_map { |partner| members(partner) }
      nisab_values = joint_nisab_values(values, partners) if partners.any? && money_nisab

      outcome = Zakat::HawlTracker.new(
        dates: dates, values: values, nisab_values: nisab_values, flows: flows, nisab: money_nisab, rule: rule,
        hawl_start_date: rule == :every_day ? profile.hawl_start_date : nil
      ).outcome

      outcome = outcome.with(status: missing_price_status(basis_metals)) unless money_nisab
      check_coverage(outcome, missing_from(outcome, members, partners, values, nisab_values))
      build_category(key, :money, money_nisab, values.last, values.last, outcome,
                     nisab_wealth: (nisab_values || values).last, nisab_partners: partner_keys)
    end

    # The category's own value when it meets the nisab alone, so an unknown
    # partner value cannot hide a known obligation; otherwise its value plus
    # the partners', or nil when a partner's value is unknown.
    def joint_nisab_values(own, partners)
      others = sum_series(partners.map { |account| value_series(account) })
      own.zip(others).map do |mine, theirs|
        next if mine.nil?
        next mine if madhhab.meets_nisab?(mine, money_nisab)

        mine + theirs if theirs
      end
    end

    # A check blocked only by a partner's unknown value is that partner's
    # missing rate, not the category's own.
    def missing_from(outcome, members, partners, values, nisab_values)
      index = outcome.missing_index
      return members unless index && nisab_values && nisab_values[index].nil? && values[index]

      partners
    end

    # Gold and silver: nisab in pure grams, zakat on the money value. An
    # account that becomes positive brings new metal (a new lot); one that
    # empties takes from the newest lots; price changes are market moves.
    def metal_category(key, members)
      gram_series = members.map { |account| gram_series(account, key) }
      if gram_series.any?(&:nil?) || unpriced_metals.include?(key) || (prices.price_per_gram(key) && !price_per_gram(key))
        return price_missing_category(key, members)
      end

      grams = sum_series(gram_series)
      values = sum_series(members.map { |account| value_series(account) })
      flows = sum_series(members.map { |account| metal_flows(value_series(account)) }) if madhhab.lots?
      nisab = madhhab.nisab_grams(key)
      outcome = Zakat::HawlTracker.new(
        dates: dates, values: values, nisab_values: grams, flows: flows, nisab: nisab,
        rule: madhhab.nisab_rule(key), hawl_start_date: profile.hawl_start_date
      ).outcome

      check_coverage(outcome, members)
      build_category(key, :grams, nisab, grams.last, values.last, outcome)
    end

    def metal_flows(values)
      values.each_with_index.map do |value, index|
        previous = index.zero? ? 0.to_d : values[index - 1]
        next if previous.nil? || value.nil?

        if previous <= 0 && value.positive? then value
        elsif previous.positive? && value <= 0 then -previous
        else 0.to_d
        end
      end
    end

    def price_missing_category(key, members)
      value_today = sum_known(members.map { |account| value_series(account).last })
      outcome = Zakat::HawlTracker::Outcome.new(status: missing_price_status([ key ]))
      build_category(key, :grams, madhhab.nisab_grams(key), nil, value_today, outcome)
    end

    # Due is the sum over every completed hawl, each at its value on its due
    # date.
    def build_category(key, unit, nisab, wealth_today, value_today, outcome, nisab_wealth: wealth_today, nisab_partners: [])
      Zakat::Result::Category.new(
        key: key, unit: unit, nisab: nisab, nisab_rule: madhhab.nisab_rule(key),
        wealth_today: wealth_today, value_today: value_today, status: outcome.status,
        nisab_wealth: nisab_wealth, nisab_partners: nisab_partners,
        hawl_start: outcome.hawl_start, due_date: outcome.due_date, broke_on: outcome.broke_on,
        lots: outcome.lots, completed: outcome.completed,
        start_unknown: outcome.start_unknown, due_date_estimated: outcome.due_date_estimated,
        due: outcome.status.in?([ :price_missing, :fx_missing ]) ? nil : zakat_on(outcome.completed),
        known_due: (zakat_on(outcome.completed) if outcome.status == :fx_missing && outcome.completed.any?)
      )
    end

    def zakat_on(lots)
      madhhab.rate * lots.sum(0.to_d, &:amount)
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
      unless parts
        required = METALS.select { |metal| members(metal).any? }
        required |= basis_metals unless money_nisab
        return combined_price_missing(members, missing_price_status(required))
      end

      values = pooled_values
      flows = pooled_flows(members) if madhhab.lots?
      outcome = Zakat::HawlTracker.new(
        dates: dates, values: values, nisab_values: parts, nisab: 1, flows: flows,
        rule: :every_day, hawl_start_date: profile.hawl_start_date
      ).outcome

      # Weighed metal without a price has no value on the days it is held, so
      # the walk stops on the first one (DECISIONS T35). That is the price,
      # not an exchange rate gap.
      unpriced, priced = members.partition { |account| price_needed?(account) }
      price_blocked = outcome.missing_index && unpriced.any? { |account| value_series(account)[outcome.missing_index].nil? } &&
        priced.none? { |account| value_series(account)[outcome.missing_index].nil? }
      check_coverage(outcome, priced) unless price_blocked
      # Hawls completed before a gap are kept, but only those whose debts are
      # known on their due date.
      completed = outcome.completed.map { |lot| after_debts(lot, values, parts) }
      status = price_blocked ? :price_missing : combined_status(outcome, completed)
      Zakat::Result::Category.new(
        key: :combined, unit: :parts, nisab: 1.to_d, nisab_rule: :every_day,
        wealth_today: (parts.last && debts_today && net_parts(parts.last, debts_today) unless price_blocked),
        value_today: values.last && debts_today && [ values.last - debts_today, 0 ].max,
        status: status, hawl_start: outcome.hawl_start, due_date: outcome.due_date, broke_on: outcome.broke_on,
        lots: outcome.lots, completed: completed.compact,
        start_unknown: outcome.start_unknown, due_date_estimated: outcome.due_date_estimated,
        due: status.in?(%i[fx_missing price_missing]) ? nil : zakat_on(completed),
        known_due: (zakat_on(completed.compact) if status.in?(%i[fx_missing price_missing]) && completed.compact.any?)
      )
    end

    # The pool's daily flows. The balance of weighed gold or silver is only a
    # book value, so its flow follows its weighed value (DECISIONS H11, H12):
    # - zero to positive: its weighed value, a new lot with its own hawl, when
    #   it came from outside or when another gold or silver account empties
    #   that day (that one leaves at its own weighed value, so an exchange is
    #   the same wealth). If cash, trade and shares have a net outflow that
    #   day, it is read as bought with that money: the book flow is kept, and
    #   the difference from its value is a market move on the lots that paid
    #   for it (D-45);
    # - positive to zero: minus the previous day's weighed value;
    # - any other day: none, since the weight did not change and a balance
    #   edit is not money.
    # This is an assumption, like the same-day netting of other flows: metal
    # from outside on the same day as an unrelated outflow is read as a
    # purchase. An amount needed for the choice that is unknown leaves the
    # day's flow unknown.
    def pooled_flows(members)
      metals, money = members.partition { |account| METALS.include?(ruling(account).category) }
      money_flow = sum_series(money.map { |account| money_series(account)[:flows] })

      sum_series(members.map do |account|
        book = money_series(account)[:flows]
        next book unless weighed_metal?(account)

        balances = native_series[account.id][:values]
        metal_flows(value_series(account)).each_with_index.map do |flow, index|
          next flow unless index.positive? && !balances[index - 1].positive? && balances[index].positive?
          next flow if metals.any? { |other| other != account && emptied?(other, index) }
          next nil if money_flow[index].nil?

          money_flow[index].negative? ? book[index] : flow
        end
      end)
    end

    def emptied?(account, index)
      balances = native_series[account.id][:values]
      balances[index - 1].positive? && !balances[index].positive?
    end

    def combined_status(outcome, completed)
      return :fx_missing if outcome.missing_index || completed.include?(nil)

      @zeroed_by_debts = outcome.completed.zip(completed).any? { |before, after| before.amount.positive? && after.amount.zero? }
      return :due if completed.any? { |lot| lot.amount.positive? }

      outcome.lots.any? ? :in_hawl : :below_nisab
    end

    def combined_share_category(key, members)
      value = sum_known(members.map { |account| value_series(account).last })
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

    def combined_price_missing(members, status)
      Zakat::Result::Category.new(
        key: :combined, unit: :parts, nisab: 1.to_d, nisab_rule: :every_day, wealth_today: nil,
        value_today: sum_known(members.map { |account| value_series(account).last }), status: status,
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
            next if gold_grams[i].nil? || silver_grams[i].nil? || money[i].nil?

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
      debts = debt_at(index)
      return unless debts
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

    # Only due dates and today's net estimate consume liability conversions.
    def debt_at(index)
      @debts ||= {}
      @debts.fetch(index) do
        @debts[index] = sum_known(accounts.select(&:liability?).map do |account|
          amount = [ native_series[account.id][:values][index], 0 ].max
          converter.convert(amount, account.currency, dates[index], purpose: :debt)
        end)
      end
    end

    def debts_today
      madhhab.deduct_debts? && zakatable_members.any? ? debt_at(dates.size - 1) : 0.to_d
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
      fx_rate = converter.rate(account.currency, today)
      notes = ruling.notes.dup
      notes << :negative_balance if balance.negative? && account.asset?
      if price_needed?(account)
        notes << :price_missing
      elsif fx_rate.nil? && account.asset? && value_series(account).last.nil?
        notes << :fx_missing
      end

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
    # or for one Hijri year back when there is none. A hawl anchored to an
    # older start date can begin before the window, but payments before the
    # window are never credited against obligations inside it.
    def paid_from(categories)
      starts = categories.flat_map { |category| category.completed.map(&:start_date) + [ category.hawl_start ] }
      [ starts.compact.min || Zakat::HijriDate.shift_years(today, -1), dates.first ].max
    end

    def payments
      @payments ||= Zakat::Payments.new(user: user, window: dates.first..today, converter: converter)
    end

    # --- Alerts and monthly breakdown ---------------------------------------

    def missing_prices(categories)
      metals = categories.filter_map do |category|
        category.key if category.unit == :grams && category.wealth_today.nil? && !prices.price_per_gram(category.key)
      end
      metals |= unpriced_metals
      return metals if money_nisab || categories.all? { |category| category.unit == :grams }

      # A required metal price also satisfies the lowest available basis.
      basis = profile.nisab_basis.to_sym
      return metals if (basis == :lowest && metals.any?) || basis_metals.any? { |metal| prices.price_per_gram(metal) }

      metals | [ basis ]
    end

    def alerts(categories)
      list = []
      if categories.any?(&:price_missing?) || (unpriced_metals.any? && categories.any?(&:unavailable?))
        list << Zakat::Result::Alert.new(key: :price_missing, params: { metals: missing_prices(categories) })
      elsif categories.any? && profile.nisab_basis == "lowest" && money_nisab && METALS.one? { |metal| price_per_gram(metal) }
        list << Zakat::Result::Alert.new(key: :enter_both_prices)
      end
      list << Zakat::Result::Alert.new(key: :below_nisab_after_debts) if @zeroed_by_debts
      categories.each do |category|
        next unless category.broke_on && profile.hawl_start_date

        list << Zakat::Result::Alert.new(key: :hawl_broke, params: { category: category.key, broke_on: category.broke_on, new_start: category.hawl_start })
      end
      unknown = categories.select(&:start_unknown).map(&:key)
      list << Zakat::Result::Alert.new(key: :start_unknown, params: { categories: unknown }) if unknown.any?
      line_items.select { |item| item.rule_key == :receivable_insolvent }.each do |item|
        dropped = balance_drop_amount(item.account)
        next unless dropped.positive?

        params = { account: item.account, amount: dropped, currency: item.currency }
        list << Zakat::Result::Alert.new(key: :receivable_balance_dropped, params: params)
      end
      (line_items + liabilities).each do |item|
        list << Zakat::Result::Alert.new(key: :negative_balance, params: { account: item.account }) if item.negative_balance?
      end
      list + converter.gaps.map { |gap| Zakat::Result::Alert.new(key: :fx_missing, params: gap) }
    end

    # A drop in an insolvent receivable's balance may be money received, but it
    # may also be a correction or write-off, so the alert only reports the drop
    # and never claims collection (spec §4.7).
    def balance_drop_amount(account)
      values = native_series[account.id][:values]
      values.each_cons(2).sum(0.to_d) { |before, after| [ before - after, 0 ].max }
    end

    def monthly(categories)
      (0...MONTHS).map { |back| today.beginning_of_month << back }.reverse.map do |month|
        month_end = [ month.end_of_month, today ].min
        index = dates.index(month_end)
        wealth = categories.to_h do |category|
          group = category.key == :combined ? zakatable_members : members(category.key)
          amounts = group.map do |account|
            value = value_series(account)[index]
            # Unpriced weighed metal is unknown for its price, not a rate.
            converter.record_gap(account.currency, month_end, :monthly) if value.nil? && month_end != today && !price_needed?(account)
            value
          end
          [ category.key, sum_known(amounts) ]
        end
        months = month..month.end_of_month
        due = categories.sum(0.to_d) do |category|
          madhhab.rate * category.completed.select { |lot| months.cover?(lot.due_date) }.sum(0.to_d, &:amount)
        end

        Zakat::Result::Month.new(month: month, wealth: wealth, due: due, paid: payments.total(month..month_end))
      end
    end
end
