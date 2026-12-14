# Walks one category's daily wealth over the window and records every
# completed hawl (one lunar year of ownership) with the value it had on its
# due date (spec §6.3–§6.5). Zakat owed for a completed hawl stays owed, even
# if the money is spent or the hawl breaks later; each completed year is owed
# separately.
#
# `values` is the category wealth W in money, one entry per day of `dates`
# (contiguous days ending today). `nisab_values` is what is compared with the
# nisab: the same money, or pure grams for gold and silver. `flows` is money
# that came in (positive) or went out (negative) each day, as opposed to price
# and FX moves; without flows the category is one lot.
class Zakat::HawlTracker
  # `lots` are the open hawls today (estimates at today's value); `completed`
  # are finished hawls, with their value on the due date.
  Outcome = Data.define(:status, :hawl_start, :due_date, :broke_on, :lots, :completed, :missing_index) do
    def initialize(status:, hawl_start: nil, due_date: nil, broke_on: nil, lots: [], completed: [], missing_index: nil)
      super
    end
  end

  # Decimal places kept when a price or FX move is shared between lots.
  SHARE_PRECISION = 10

  attr_reader :dates, :values, :nisab_values, :flows, :nisab, :rule, :today, :hawl_start_date

  def initialize(dates:, values:, nisab:, rule:, flows: nil, nisab_values: nil, hawl_start_date: nil)
    [ values, flows, nisab_values ].compact.each do |series|
      raise ArgumentError, "series and dates differ in length" unless series.size == dates.size
    end

    @dates = dates
    @values = values.map { |value| value&.to_d }
    @nisab_values = nisab_values ? nisab_values.map { |value| value&.to_d } : @values
    @flows = flows&.map { |value| value&.to_d }
    @nisab = nisab&.to_d
    @rule = rule.to_sym
    @today = dates.last
    @hawl_start_date = hawl_start_date
  end

  def outcome
    @outcome ||= if nisab.nil?
      Outcome.new(status: :price_missing)
    elsif rule == :end_of_hawl
      end_of_hawl_outcome
    else
      every_day_outcome
    end
  end

  private
    # Cash, gold, silver and shares: one day below nisab breaks the hawl, and
    # the next hawl starts on the next day at or above nisab. Days before the
    # user's own hawl start date are ignored.
    #
    # Money in opens a new lot; money out takes from the newest lots first (an
    # assumption that protects the hawl of older money); any other change
    # (prices, FX) is spread over the open lots by size. Transfers inside the
    # category net to zero. A lot that reaches its due date is recorded and
    # renews on that anniversary.
    def every_day_outcome
      lots = nil
      hawl_start = nil
      broke_on = nil
      completed = []

      dates.each_with_index do |date, index|
        next if hawl_start_date && date < hawl_start_date

        return missing(index) if nisab_values[index].nil? || values[index].nil?

        if nisab_values[index] < nisab
          broke_on = date if lots
          lots = nil
          hawl_start = nil
          next
        end

        if lots
          return missing(index) if flows && flows[index].nil?

          apply_flow(lots, flows ? flows[index] : 0.to_d, date)
          spread_market_move(lots, values[index] - lots.sum { |lot| lot[:amount] }, date)
          lots.reject! { |lot| lot[:amount] <= 0 }
        else
          hawl_start = date
          lots = [ new_lot(date, values[index]) ]
        end

        lots.each do |lot|
          next unless lot[:due] == date

          completed << Zakat::Lot.new(start_date: lot[:start], amount: lot[:amount], due_date: date)
          renew(lot)
        end
      end

      open_lots = (lots || []).map { |lot| Zakat::Lot.new(start_date: lot[:start], amount: lot[:amount], due_date: lot[:due]) }
      Outcome.new(
        status: status(completed, lots ? :in_hawl : :below_nisab),
        hawl_start: hawl_start, due_date: open_lots.map(&:due_date).min,
        broke_on: broke_on, lots: open_lots, completed: completed
      )
    end

    # Trade goods: a hawl runs from the first day with stock after a day with
    # none, and nisab is checked only on each anniversary of that first day.
    def end_of_hawl_outcome
      hawl = nil
      completed = []

      dates.each_with_index do |date, index|
        # A missing conversion here represents positive stock. Its monetary
        # value matters only on an anniversary or for the current open lot.
        if values[index]&.zero? || values[index]&.negative?
          hawl = nil
          next
        end

        hawl ||= new_hawl(date)
        next unless hawl[:due] == date

        return missing(index) if values[index].nil?

        completed << Zakat::Lot.new(start_date: hawl[:start], amount: values[index], due_date: date) if values[index] >= nisab
        renew(hawl)
      end

      # All anniversaries were valued. Today's unpriced stock only prevents
      # estimating the open lot, whose dates are already known.
      if values.last.nil?
        return Outcome.new(status: status(completed, :in_hawl), hawl_start: hawl[:start], due_date: hawl[:due],
                           completed: completed, missing_index: values.size - 1)
      end

      if values.last.positive?
        open_lot = Zakat::Lot.new(start_date: hawl[:start], amount: values.last, due_date: hawl[:due])
        Outcome.new(status: status(completed, :in_hawl), hawl_start: hawl[:start], due_date: open_lot.due_date,
                    lots: [ open_lot ], completed: completed)
      else
        Outcome.new(status: status(completed, :empty), completed: completed)
      end
    end

    def missing(index)
      Outcome.new(status: :fx_missing, missing_index: index)
    end

    def status(completed, otherwise)
      completed.any? ? :due : otherwise
    end

    def new_hawl(start)
      { anchor: start, year: 1, start: start, due: Zakat::HijriDate.anniversary(start) }
    end

    # A short month can clip this anniversary without changing the original day.
    def renew(hawl)
      hawl[:start] = hawl[:due]
      hawl[:year] += 1
      hawl[:due] = Zakat::HijriDate.shift_years(hawl[:anchor], hawl[:year])
    end

    def new_lot(start, amount)
      new_hawl(start).merge(amount: amount)
    end

    def apply_flow(lots, flow, date)
      if flow.positive?
        lots << new_lot(date, flow)
      elsif flow.negative?
        take_newest_first(lots, -flow)
      end
    end

    def take_newest_first(lots, amount)
      lots.reverse_each do |lot|
        break if amount <= 0

        taken = [ lot[:amount], amount ].min
        lot[:amount] -= taken
        amount -= taken
      end
    end

    # The move is whatever is left once flows are applied, so the lots always
    # add up to the day's wealth. Each share is rounded because BigDecimal keeps
    # every digit: unrounded, the amounts grow longer each day and a multi-year
    # walk slows to a halt. The rounding remainder is absorbed by the next day's
    # move.
    def spread_market_move(lots, move, date)
      return if move.zero?

      total = lots.sum { |lot| lot[:amount] }
      if total.positive?
        lots.each { |lot| lot[:amount] += (move * lot[:amount] / total).round(SHARE_PRECISION) }
      elsif move.positive?
        lots << new_lot(date, move)
      end
    end
end
