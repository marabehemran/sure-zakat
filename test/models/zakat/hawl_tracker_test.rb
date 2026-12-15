require "test_helper"

class Zakat::HawlTrackerTest < ActiveSupport::TestCase
  NISAB = 1000

  setup do
    @today = Date.new(2026, 12, 4)
    @dates = ((@today - 799)..@today).to_a
  end

  test "below nisab today means no hawl and no zakat" do
    outcome = track(values: [ 0 ] * 600 + [ 5000 ] * 199 + [ 999 ])

    assert_equal :below_nisab, outcome.status
    assert_nil outcome.hawl_start
    assert_empty outcome.lots
  end

  test "reaching the nisab exactly is enough" do
    outcome = track(values: [ NISAB ] * 800)

    assert_equal :due, outcome.status
    assert_equal @dates.first, outcome.hawl_start
  end

  test "above nisab all window: the hawl starts at the window start and the lot is due" do
    outcome = track(values: [ 2000 ] * 800, flows: [ 0 ] * 800)

    assert_equal :due, outcome.status
    assert_equal @dates.first, outcome.hawl_start
    assert_equal Zakat::HijriDate.anniversary(@dates.first), outcome.completed.first.due_date
    assert_equal [ 2000 ], outcome.lots.map(&:amount)
  end

  test "hawl break: one day below nisab mid-year restarts the hawl the next day" do
    values = [ 2000 ] * 800
    values[500] = 999
    outcome = track(values: values)

    assert_equal @dates[501], outcome.hawl_start
    assert_equal Zakat::HijriDate.anniversary(@dates[501]), outcome.due_date
    assert_equal [ @dates[501] ], outcome.lots.map(&:start_date)
    assert_equal [ Zakat::HijriDate.anniversary(@dates.first) ], outcome.completed.map(&:due_date),
                 "the year completed before the break stays owed"
  end

  test "a break after the user's own hawl start is reported" do
    values = [ 2000 ] * 800
    values[600] = 10
    outcome = track(values: values, hawl_start_date: @dates[100])

    assert_equal @dates[600], outcome.broke_on
    assert_equal @dates[601], outcome.hawl_start
  end

  test "the user's hawl start is used when no break followed it" do
    values = [ 2000 ] * 800
    values[50] = 10
    outcome = track(values: values, hawl_start_date: @dates[100])

    assert_nil outcome.broke_on
    assert_equal @dates[100], outcome.hawl_start
  end

  test "salary mid-year gets its own lot and due date" do
    values = [ 2000 ] * 700 + [ 2500 ] * 100
    flows = [ 0 ] * 800
    flows[700] = 500
    outcome = track(values: values, flows: flows, hawl_start_date: @dates[600])

    assert_equal [ @dates[600], @dates[700] ], outcome.lots.map(&:start_date)
    assert_equal [ 2000, 500 ], outcome.lots.map(&:amount)
    assert_equal Zakat::HijriDate.anniversary(@dates[700]), outcome.lots.last.due_date
  end

  test "a withdrawal takes from the newest lot first" do
    values = [ 2000 ] * 700 + [ 2500 ] * 50 + [ 2200 ] * 50
    flows = [ 0 ] * 800
    flows[700] = 500
    flows[750] = -300
    outcome = track(values: values, flows: flows, hawl_start_date: @dates[600])

    assert_equal [ 2000, 200 ], outcome.lots.map(&:amount)
  end

  test "a withdrawal larger than the newest lot moves on to the older one" do
    values = [ 3000 ] * 700 + [ 3500 ] * 50 + [ 2800 ] * 50
    flows = [ 0 ] * 800
    flows[700] = 500
    flows[750] = -700
    outcome = track(values: values, flows: flows, hawl_start_date: @dates[600])

    assert_equal [ @dates[600] ], outcome.lots.map(&:start_date)
    assert_equal [ 2800 ], outcome.lots.map(&:amount)
  end

  test "market moves are spread over the lots by size" do
    values = [ 3000 ] * 700 + [ 4000 ] * 50 + [ 4400 ] * 50
    flows = [ 0 ] * 800
    flows[700] = 1000
    outcome = track(values: values, flows: flows, hawl_start_date: @dates[600])

    assert_equal [ 3300, 1100 ], outcome.lots.map(&:amount)
  end

  test "a transfer inside the category nets to zero and opens no lot" do
    flows = [ 0 ] * 800
    outcome = track(values: [ 2000 ] * 800, flows: flows, hawl_start_date: @dates[300])

    assert_equal 1, outcome.lots.size
  end

  test "a lot is recorded when its year completes and starts its next year; newer lots stay open" do
    values = [ 2000 ] * 790 + [ 2500 ] * 10
    flows = [ 0 ] * 800
    flows[790] = 500
    outcome = track(values: values, flows: flows, hawl_start_date: @dates[100])

    first_due = Zakat::HijriDate.anniversary(@dates[100])
    assert_equal [ 2000 ], outcome.completed.map(&:amount)
    assert_equal [ first_due, @dates[790] ], outcome.lots.map(&:start_date)
  end

  test "money spent after its due date stays owed" do
    values = [ 0 ] * 100 + [ 2000 ] * 600 + [ 0 ] * 100
    outcome = track(values: values, flows: [ 0 ] * 800)

    assert_equal :due, outcome.status
    assert_equal [ 2000 ], outcome.completed.map(&:amount)
    assert_empty outcome.lots
  end

  test "the zakat is on the value on the due date, not today's value" do
    due_index = @dates.index(Zakat::HijriDate.anniversary(@dates[100]))
    values = [ 0 ] * 100 + [ 2000 ] * (due_index - 99) + [ 5000 ] * (799 - due_index)
    outcome = track(values: values, flows: [ 0 ] * 800)

    assert_equal [ 2000 ], outcome.completed.map(&:amount)
    assert_equal [ 5000 ], outcome.lots.map(&:amount)
  end

  test "each completed year is owed separately" do
    outcome = track(values: [ 2000 ] * 800, flows: [ 0 ] * 800)

    first_due = Zakat::HijriDate.anniversary(@dates.first)
    assert_equal [ first_due, Zakat::HijriDate.shift_years(@dates.first, 2) ], outcome.completed.map(&:due_date)
    assert_equal [ 2000, 2000 ], outcome.completed.map(&:amount)
  end

  test "trade: each completed year at or above nisab is owed" do
    outcome = track(values: [ 2000 ] * 800, rule: :end_of_hawl)

    assert_equal [ 2000, 2000 ], outcome.completed.map(&:amount)
  end

  test "trade: below nisab mid-year but above at the hawl end is due" do
    start = @dates[200]
    due_index = @dates.index(Zakat::HijriDate.anniversary(start))
    values = [ 0 ] * 200 + [ 1500 ] * 600
    (300..400).each { |i| values[i] = 100 }
    values[due_index] = 1200
    outcome = track(values: values, rule: :end_of_hawl)

    assert_equal :due, outcome.status
    assert_equal [ start ], outcome.completed.map(&:start_date)
    assert_equal [ 1200 ], outcome.completed.map(&:amount)
  end

  test "trade: below nisab on the due date is not due and renewal stays on the anniversary" do
    start = @dates[200]
    due_date = Zakat::HijriDate.anniversary(start)
    values = [ 0 ] * 200 + [ 1500 ] * 600
    values[@dates.index(due_date)] = 999
    outcome = track(values: values, rule: :end_of_hawl)

    assert_equal :in_hawl, outcome.status
    assert_equal due_date, outcome.hawl_start
  end

  test "trade: stock sold after its due date stays due" do
    start = @dates[200]
    due_index = @dates.index(Zakat::HijriDate.anniversary(start))
    values = [ 0 ] * 200 + [ 1500 ] * 600
    (due_index + 5...800).each { |i| values[i] = 0 }
    outcome = track(values: values, rule: :end_of_hawl)

    assert_equal :due, outcome.status
    assert_equal [ 1500 ], outcome.completed.map(&:amount)
  end

  test "trade: the nisab check on the due date uses nisab_values, zakat stays on its own value" do
    start = @dates[200]
    due_index = @dates.index(Zakat::HijriDate.anniversary(start))
    values = [ 0 ] * 200 + [ 600 ] * 600
    nisab_values = values.map { |value| value + 500 }
    outcome = track(values: values, nisab_values: nisab_values, rule: :end_of_hawl)

    assert_equal :due, outcome.status
    assert_equal [ 600 ], outcome.completed.map(&:amount)
    assert_equal :in_hawl, track(values: values, rule: :end_of_hawl).status, "600 alone is below nisab"

    nisab_values[due_index] = nil
    missing = track(values: values, nisab_values: nisab_values, rule: :end_of_hawl)
    assert_equal :fx_missing, missing.status
    assert_equal due_index, missing.missing_index
  end

  test "a gap keeps the hawls completed strictly before it, and nothing after" do
    first_due = Zakat::HijriDate.anniversary(@dates.first)
    values = [ 2000 ] * 800
    values[700] = nil
    outcome = track(values: values, flows: [ 0 ] * 800)

    assert_equal :fx_missing, outcome.status
    assert_equal 700, outcome.missing_index
    assert_equal [ first_due ], outcome.completed.map(&:due_date)
    assert_empty outcome.lots
    assert_nil outcome.due_date

    values[@dates.index(first_due)] = nil
    assert_empty track(values: values, flows: [ 0 ] * 800).completed, "a gap on the due date keeps nothing"
  end

  test "trade: an unvalued anniversary keeps the earlier completed hawls" do
    first_due = Zakat::HijriDate.anniversary(@dates.first)
    second_due = Zakat::HijriDate.anniversary(first_due)
    values = [ 1500 ] * 800
    values[@dates.index(second_due)] = nil
    outcome = track(values: values, rule: :end_of_hawl)

    assert_equal :fx_missing, outcome.status
    assert_equal [ first_due ], outcome.completed.map(&:due_date)
    assert_equal [ 1500 ], outcome.completed.map(&:amount)
  end

  test "trade: no stock today means no hawl" do
    assert_equal :empty, track(values: [ 0 ] * 600 + [ 1500 ] * 199 + [ 0 ], rule: :end_of_hawl).status
  end

  test "missing price means no nisab check" do
    assert_equal :price_missing, Zakat::HawlTracker.new(dates: @dates, values: [ 1 ] * 800, nisab: nil, rule: :every_day).outcome.status
  end

  test "daily renewal preserves each Hijri anniversary and cumulative due" do
    assert_renewals(:every_day)
  end

  test "trade renewal preserves each Hijri anniversary and cumulative due" do
    assert_renewals(:end_of_hawl)
  end

  test "independent money retains its own Jumada al-Akhirah anniversary across renewals" do
    start = Zakat::HijriDate.new(1446, 1, 1).to_date
    acquired = Zakat::HijriDate.new(1446, 6, 11).to_date
    expected = [ 1447, 1448, 1449 ].map { |year| Zakat::HijriDate.new(year, 6, 11).to_date }
    @dates = (start..expected.last).to_a
    values = @dates.map { |date| date < acquired ? 2000 : 5000 }
    flows = @dates.map { |date| date == acquired ? 3000 : 0 }
    completed = track(values: values, flows: flows).completed

    assert_equal expected, completed.select { |lot| lot.amount == 3000 }.map(&:due_date)
    original = [ 1447, 1448, 1449 ].map { |year| Zakat::HijriDate.new(year, 1, 1).to_date }
    assert_equal original, completed.select { |lot| lot.amount == 2000 }.map(&:due_date)
  end

  test "both rules restore day 30 after two shorter Dhu al-Hijjah months" do
    start = Zakat::HijriDate.new(1442, 12, 30).to_date
    expected = [ [ 1443, 29 ], [ 1444, 29 ], [ 1445, 30 ] ].map do |year, day|
      Zakat::HijriDate.new(year, 12, day).to_date
    end
    @dates = (start..expected.last).to_a
    %i[every_day end_of_hawl].each do |rule|
      outcome = track(values: [ 2000 ] * @dates.size, rule: rule)
      assert_equal expected, outcome.completed.map(&:due_date)
      assert_equal expected.last, outcome.lots.sole.start_date
    end
  end

  test "an older hawl start keeps the same anniversaries as the window moves" do
    [ Date.new(2026, 12, 15), Date.new(2026, 12, 16) ].each do |today|
      outcome = track_window(today, hawl_start_date: Date.new(2020, 6, 1))

      assert_equal [ Date.new(2024, 4, 18), Date.new(2025, 4, 8), Date.new(2026, 3, 28) ], outcome.completed.map(&:due_date)
      assert_equal Date.new(2023, 4, 30), outcome.completed.first.start_date
      assert_equal Date.new(2027, 3, 18), outcome.due_date
      assert_equal 3000, outcome.completed.sum(&:amount) * BigDecimal("0.025")
      assert_not outcome.start_unknown
    end
  end

  test "a window start on an anniversary of the older hawl start gives exactly three completed hawls" do
    anchor = Zakat::HijriDate.new(1440, 3, 10).to_date
    today = Zakat::HijriDate.new(1448, 3, 10).to_date
    outcome = track_window(today, hawl_start_date: anchor)

    expected = [ 1446, 1447, 1448 ].map { |year| Zakat::HijriDate.new(year, 3, 10).to_date }
    assert_equal expected, outcome.completed.map(&:due_date)
    assert_equal @dates.first, outcome.completed.first.start_date
    assert_equal Zakat::HijriDate.new(1449, 3, 10).to_date, outcome.due_date
  end

  test "a break inside the window restarts from the restart date, not the older anchor" do
    values = [ 40_000 ] * window(Date.new(2026, 12, 15)).size
    values[200] = 100
    outcome = track_window(Date.new(2026, 12, 15), values: values, hawl_start_date: Date.new(2020, 6, 1))
    restart = @dates[201]

    assert_equal @dates[200], outcome.broke_on
    assert_equal restart, outcome.hawl_start
    assert_equal [ Date.new(2024, 4, 18), Zakat::HijriDate.anniversary(restart), Zakat::HijriDate.shift_years(restart, 2) ],
                 outcome.completed.map(&:due_date)
  end

  test "a day-30 anchor older than the window is restored after a clipped year" do
    anchor = Zakat::HijriDate.new(1442, 12, 30).to_date
    outcome = track_window(Zakat::HijriDate.new(1447, 1, 15).to_date, hawl_start_date: anchor)

    expected = [ [ 1444, 29 ], [ 1445, 30 ], [ 1446, 29 ] ].map { |year, day| Zakat::HijriDate.new(year, 12, day).to_date }
    assert_equal expected, outcome.completed.map(&:due_date)
    assert_equal Zakat::HijriDate.new(1443, 12, 29).to_date, outcome.completed.first.start_date
  end

  test "wealth older than the window has an unknown start unless an older hawl start is given" do
    today = Date.new(2026, 12, 15)

    assert track_window(today).start_unknown
    assert_not track_window(today, hawl_start_date: Date.new(2020, 6, 1)).start_unknown
    assert track_window(today, rule: :end_of_hawl).start_unknown, "trade dates are estimates too"

    values = [ 40_000 ] * window(today).size
    values[10] = 100
    assert_not track_window(today, values: values).start_unknown, "the opening lot broke before completing a year"
    assert_not track_window(today, values: [ 0 ] * 10 + [ 40_000 ] * (window(today).size - 10)).start_unknown
  end

  test "only a due date from a lot with an unknown start is estimated" do
    today = Date.new(2026, 12, 15)
    assert track_window(today).due_date_estimated

    values = [ 40_000 ] * window(today).size
    values[500] = 100
    outcome = track_window(today, values: values)
    restart = @dates[501]

    assert_equal [ Zakat::HijriDate.anniversary(@dates.first) ], outcome.completed.first(1).map(&:due_date)
    assert outcome.start_unknown, "the completed hawl before the break still has estimated dates"
    assert_equal restart, outcome.hawl_start
    assert_not outcome.due_date_estimated, "the restart date is known"
    assert track_window(today, rule: :end_of_hawl).due_date_estimated
  end

  private
    def window(today)
      (Zakat::HijriDate.shift_years(today, -3)..today).to_a
    end

    def track_window(today, values: nil, rule: :every_day, hawl_start_date: nil)
      @dates = window(today)
      Zakat::HawlTracker.new(dates: @dates, values: values || [ 40_000 ] * @dates.size, nisab: 8500, rule: rule,
                             hawl_start_date: hawl_start_date).outcome
    end

    def assert_renewals(rule)
      start = Zakat::HijriDate.new(1444, 1, 1).to_date
      anniversaries = [ 1445, 1446, 1447 ].map { |year| Zakat::HijriDate.new(year, 1, 1).to_date }
      totals = anniversaries.map do |date|
        @dates = (start..date).to_a
        outcome = track(values: [ 10_000 ] * @dates.size, rule: rule)
        outcome.completed.sum(&:amount) * BigDecimal("0.025")
      end
      assert_equal [ 250, 500, 750 ], totals
      2.times do
        outcome = track(values: [ 10_000 ] * @dates.size, rule: rule)
        assert_equal anniversaries, outcome.completed.map(&:due_date)
        assert_equal [ start, *anniversaries.first(2) ], outcome.completed.map(&:start_date)
        assert_equal anniversaries.last, outcome.lots.sole.start_date
      end
    end

    def track(values:, flows: nil, rule: :every_day, hawl_start_date: nil, nisab_values: nil)
      Zakat::HawlTracker.new(dates: @dates, values: values, flows: flows, nisab: NISAB, rule: rule,
                             hawl_start_date: hawl_start_date, nisab_values: nisab_values).outcome
    end
end
