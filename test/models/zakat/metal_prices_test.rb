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
    travel 13.hours do
      2.times { Zakat::MetalPrices.refresh }
      assert_equal updated_at, prices.updated_at
      assert_equal :stale, prices.status
      assert_equal 100, prices.price_per_gram(:gold)
      assert_equal "timeout", DebugLogEntry.where(provider_key: "metals_dev").last.metadata["reason"]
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
end
