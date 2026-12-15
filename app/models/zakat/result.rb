# What the zakat page shows, computed on read (spec §6.8). Amounts are in the
# family currency.
Zakat::Result = Data.define(
  :status, :currency, :today, :due, :paid, :remaining, :advance_credit, :early_payment,
  :money_nisab, :debts, :categories, :line_items, :liabilities, :alerts, :monthly
) do
  # Combined shares are explanatory rows, not independent assessments. A
  # result is partial when some amount is known: a category that could be
  # calculated, or hawls an unavailable category completed before its gap.
  def self.status_for(categories)
    assessments = assessments(categories)
    return :no_eligible_accounts if assessments.empty?
    return :complete if assessments.none?(&:unavailable?)

    known = assessments.any? { |category| !category.unavailable? || category.known_due&.positive? }
    known ? :partial : :incomplete
  end

  def self.assessments(categories)
    categories.reject { |category| category.status == :combined }
  end

  def complete?
    status == :complete
  end

  # What is known while the total is not: the calculated categories plus the
  # known part of the others. Shown as a subtotal before payments, never as
  # the total.
  def partial_due
    return unless status == :partial && due.nil?

    self.class.assessments(categories).filter_map { |category| category.due || category.known_due }.sum(0.to_d)
  end

  def category(key)
    categories.find { |category| category.key == key.to_sym }
  end

  def nearest_due_date
    categories.filter_map(&:due_date).select { |date| date >= today }.min
  end

  # The headline for the summary card: shown when `due` is known, or when no
  # account is zakatable. An unknown paid or remaining amount is never shown
  # as zero.
  def summary_state
    if status == :no_eligible_accounts then :nothing_zakatable
    elsif paid.nil? || remaining.nil? then :remaining_unknown
    elsif remaining.positive? then :remaining
    elsif due.positive? then :paid_up
    elsif nearest_due_date then :in_hawl
    else :below_nisab
    end
  end

  def show_summary?
    !due.nil? || status == :no_eligible_accounts
  end

  # The FX column of the assets table is only useful when one of them is in
  # another currency.
  def foreign_currency?
    line_items.any? { |item| item.currency != currency }
  end

  # Zakat at today's value on the money that completes its year on the
  # nearest due date. Open lots are gross: debts are not deducted here.
  def next_due_estimate(rate)
    date = nearest_due_date
    lots = categories.flat_map(&:lots).select { |lot| lot.due_date == date }
    rate * lots.sum(0.to_d, &:amount) if date && lots.any?
  end

  # The nearest due date belongs to a lot whose hawl began before the window,
  # so it is an estimate.
  def nearest_due_date_estimated?
    date = nearest_due_date
    date.present? && categories.any? { |category| category.due_date_estimated && category.due_date == date }
  end
end

class Zakat::Result
  # One zakat category. `nisab` and `wealth_today` are grams for gold and
  # silver, nisab parts for the combined card (Hanbali), and money otherwise;
  # `value_today` is always money. `debts` on the result is what is deducted
  # today (0 when the madhhab does not deduct debts). `start_unknown` marks
  # hawl dates that are estimates (wealth older than the window);
  # `due_date_estimated` marks `due_date` itself as one of them.
  # `nisab_wealth` is what today's nisab check compares: `wealth_today` plus
  # the categories in `nisab_partners` (Shafi'i cash and trade goods), or nil
  # when that is unknown. It defaults to `wealth_today`.
  # `known_due` is set only when the category is unavailable but completed
  # hawls before the gap: zakat on those hawls (`completed`), while `due`, the
  # category total, stays nil.
  Category = Data.define(
    :key, :unit, :nisab, :nisab_rule, :wealth_today, :value_today, :status,
    :hawl_start, :due_date, :broke_on, :lots, :completed, :due, :start_unknown, :due_date_estimated,
    :nisab_wealth, :nisab_partners, :known_due
  ) do
    def initialize(start_unknown: false, due_date_estimated: false, nisab_partners: [], known_due: nil, **attributes)
      attributes[:nisab_wealth] = attributes[:wealth_today] unless attributes.key?(:nisab_wealth)
      super(start_unknown: start_unknown, due_date_estimated: due_date_estimated,
            nisab_partners: nisab_partners.freeze, known_due: known_due, **attributes)
    end

    def due_date_hijri
      due_date && Zakat::HijriDate.from_date(due_date)
    end

    def hawl_start_hijri
      hawl_start && Zakat::HijriDate.from_date(hawl_start)
    end

    def price_missing?
      status == :price_missing
    end

    def unavailable?
      price_missing? || status == :fx_missing
    end

    def meets_nisab?
      nisab.present? && nisab_wealth.present? && nisab_wealth >= nisab
    end

    def short_of_nisab
      return if unavailable? || nisab_wealth.nil?
      return 0.to_d if nisab.nil? || meets_nisab?

      nisab - nisab_wealth
    end

    # Zakat at today's value if each open lot completed its year now.
    def upcoming_estimate(rate)
      rate * lots.sum(0.to_d, &:amount)
    end
  end

  Alert = Data.define(:key, :params) do
    def initialize(key:, params: {})
      super(key: key.to_sym, params: params.freeze)
    end
  end

  # One month of the breakdown: wealth at month end per category (money),
  # zakat on hawls completed in the month, and the Zakat category payments in
  # the month.
  Month = Data.define(:month, :wealth, :due, :paid)
end
