require "test_helper"

class Zakat::MetalPricesTest < ActiveSupport::TestCase
  setup do
    @profile = zakat_profiles(:family_admin)
    @profile.update!(price_mode: "automatic")
    @quote = {
      "metal_at" => Time.current.to_i, "fx_at" => Time.current.to_i,
      "gold" => "110.1234", "silver" => "1.25", "currencies" => { "USD" => "1", "ILS" => "0.25" }
    }
    @provider = Provider::MetalsDev.new
    Provider::MetalsDev.stubs(:configured?).returns(true)
    Provider::MetalsDev.stubs(:new).returns(@provider)
    @success = Provider::Response.new(success?: true, data: @quote, error: nil)
    @failure = Provider::Response.new(success?: false, data: nil, error: Provider::Error.new("error", failure_code: :timeout))
  end

  test "a second worker entering during HTTP and a later job share one reservation" do
    @provider.expects(:latest).once.with do
      RefreshMetalPricesJob.perform_now
      true
    end.returns(@success)
    RefreshMetalPricesJob.perform_now
    RefreshMetalPricesJob.perform_now

    assert_equal :fresh, prices.status
    assert_equal BigDecimal("110.1234"), prices.price_per_gram(:gold)
    @profile.user.family.currency = "ILS"
    assert_equal BigDecimal("440.4936"), prices.price_per_gram(:gold)
    assert_equal BigDecimal("5"), prices.price_per_gram(:silver)
  end

  test "a failure consumes the attempt and preserves last successful time with manual fallback" do
    @provider.expects(:latest).twice.returns(@success, @failure)
    Zakat::MetalPrices.refresh
    updated_at = prices.updated_at
    travel 37.hours do
      2.times { Zakat::MetalPrices.refresh }
      assert_equal updated_at, prices.updated_at
      assert_equal :stale, prices.status
      assert_equal 100, prices.price_per_gram(:gold)
      assert_equal "timeout", DebugLogEntry.where(provider_key: "metals_dev").last.metadata["reason"]
    end
  end

  # Requests are reserved every 12 hours, but a quote stays valid for 36, so
  # one failed refresh does not drop the automatic prices (DECISIONS T36).
  test "a quote survives one failed refresh 13 hours later" do
    @provider.expects(:latest).twice.returns(@success, @failure)
    Zakat::MetalPrices.refresh
    updated_at = prices.updated_at
    travel 13.hours do
      Zakat::MetalPrices.refresh
      assert_equal :fresh, prices.status
      assert_equal BigDecimal("110.1234"), prices.price_per_gram(:gold)
      assert_equal updated_at, prices.updated_at
    end
  end

  test "a quote is fresh until 36 hours, then the saved manual prices are used" do
    base = Time.zone.parse("2026-12-15 05:15:00 UTC")
    travel_to(base) do
      @provider.expects(:latest).once.returns(quote_response(gold: "110.1234"))
      Zakat::MetalPrices.refresh
    end
    travel_to(base + 36.hours - 1.second) do
      assert_equal :fresh, prices.status
      assert_equal BigDecimal("110.1234"), prices.price_per_gram(:gold)
    end
    travel_to(base + 36.hours) do
      assert_equal :stale, prices.status
      assert_equal 100, prices.price_per_gram(:gold)
    end
  end

  test "a successful refresh after a failed one replaces the quote" do
    base = Time.zone.parse("2026-12-15 05:15:00 UTC")
    first = travel_to(base) { quote_response(gold: "110.1234") }
    second = travel_to(base + 26.hours) { quote_response(gold: "120") }
    @provider.expects(:latest).times(3).returns(first, @failure, second)
    travel_to(base) { Zakat::MetalPrices.refresh }
    travel_to(base + 13.hours) { Zakat::MetalPrices.refresh }
    travel_to(base + 26.hours) do
      Zakat::MetalPrices.refresh
      assert_equal :fresh, prices.status
      assert_equal BigDecimal("120"), prices.price_per_gram(:gold)
      assert_equal Time.current.to_i, prices.updated_at.to_i
    end
  end

  test "no quote and no manual price keep the calculation incomplete" do
    @profile.update!(gold_price_per_gram: nil, silver_price_per_gram: nil)
    @provider.expects(:latest).never
    assert_equal :unavailable, prices.status
    assert_nil prices.price_per_gram(:gold)
    assert_nil Zakat::Calculator.new(user: @profile.user, profile: @profile).result.money_nisab
  end

  test "unsupported currency falls back to manual prices in their own currency" do
    @provider.expects(:latest).returns(@success)
    Zakat::MetalPrices.refresh
    @profile.price_currency = "EUR"
    @profile.user.family.currency = "GBP"

    assert_equal :unsupported, prices.status
    assert_equal "EUR", prices.currency
    assert_equal 100, prices.price_per_gram(:gold)
  end

  test "manual mode ignores shared prices and retains unrelated preferences" do
    @provider.expects(:latest).once.returns(@success)
    Zakat::MetalPrices.refresh
    @profile.user.with_locked_preferences { |prefs| prefs["show_balance_updates"] = true }
    @profile.update!(price_mode: "manual")
    RefreshMetalPricesJob.perform_now

    assert_equal :manual, prices.status
    assert_equal 100, prices.price_per_gram(:gold)
    assert @profile.user.reload.preferences["show_balance_updates"]
  end

  test "invalid settings leave the previous mode intact" do
    assert_not @profile.update(price_mode: "manual", gold_price_per_gram: -1)
    assert_equal "automatic", ZakatProfile.find(@profile.id).price_mode
  end

  private
    def prices
      Zakat::MetalPrices.new(@profile)
    end

    def quote_response(gold:)
      data = @quote.merge("gold" => gold, "metal_at" => Time.current.to_i, "fx_at" => Time.current.to_i)
      Provider::Response.new(success?: true, data: data, error: nil)
    end
end
