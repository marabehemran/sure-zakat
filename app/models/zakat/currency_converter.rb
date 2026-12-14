# Daily FX rates for one page, into one target currency. Rates for a currency
# pair are loaded in one query over the whole window and cached; a day with no
# stored rate uses the latest earlier one, like ExchangeRate's own lookback.
class Zakat::CurrencyConverter
  def initialize(to:, window:)
    @to = to
    @window = window
    @series = {}
    @missing = {}
  end

  # Rate from `from` to the target currency on `date`, or nil when none exists.
  def rate(from, date)
    return 1.to_d if from == @to

    dates, rates = series_for(from)
    index = dates.bsearch_index { |rate_date| rate_date > date }
    index = index ? index - 1 : dates.size - 1
    index.negative? ? nil : rates[index]
  end

  def convert(amount, from, date, purpose: nil)
    return 0.to_d if amount.zero?

    multiplier = rate(from, date)
    record_gap(from, date, purpose) if purpose && !multiplier
    amount * multiplier if multiplier
  end

  # Only record gaps when a consumer actually needs the conversion.
  def record_gap(from, date, purpose)
    key = [ from, purpose ]
    first, last = @missing[key] || [ date, date ]
    @missing[key] = [ [ first, date ].min, [ last, date ].max ]
  end

  def gaps
    @missing.map do |(from, purpose), (first, last)|
      { from: from, to: @to, purpose: purpose, first: first, last: last }
    end
  end

  private
    def series_for(from)
      @series[from] ||= begin
        scope = ExchangeRate.where(from_currency: from, to_currency: @to).where("rate > 0 AND rate < 'Infinity'::numeric")
        earlier = scope.where(date: ...@window.first).order(date: :desc).limit(1)
        rows = scope.where(date: @window).or(scope.where(id: earlier.select(:id))).order(:date).pluck(:date, :rate)
        [ rows.map(&:first), rows.map { |row| row.last.to_d } ]
      end
    end
end
