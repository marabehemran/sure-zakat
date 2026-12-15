# One durable, shared snapshot for the whole installation. No user data or credentials.
class Zakat::MetalPrices
  CACHE_KEY = "metals_dev_latest_usd_g"
  INTERVAL = 12.hours
  # A quote stays valid long enough to survive one failed refresh. Failed
  # requests still consume quota, so a failure is not retried sooner.
  STALE_AFTER = 36.hours

  def self.refresh
    return unless Provider::MetalsDev.configured?

    row = Setting.find_or_create_by!(var: CACHE_KEY)
    # Reserve the attempt before doing I/O. Failed requests also consume quota.
    claimed = row.with_lock do
      state = row.value || {}
      next false if state["attempted_at"].to_i > INTERVAL.ago.to_i

      row.update!(value: state.merge("attempted_at" => Time.current.to_i))
    end
    return unless claimed

    response = Provider::MetalsDev.new.latest
    if response.success?
      row.update!(value: row.value.merge("quote" => response.data, "updated_at" => Time.current.to_i))
    else
      DebugLogEntry.capture(category: "provider_sync", level: "warn", provider_key: "metals_dev",
        source: name, message: "Metal price refresh failed", metadata: { reason: response.error.failure_code })
    end
  end

  attr_reader :status, :updated_at

  def initialize(profile)
    @profile = profile
    @status = :manual
    return unless profile.price_mode == "automatic"

    state = Setting.find_by(var: CACHE_KEY)&.value
    @quote = state&.fetch("quote", nil)
    @updated_at = Time.zone.at(state["updated_at"]) if @quote
    @status = quote_status
  end

  def currency
    status == :fresh ? @profile.user.family.currency : @profile.effective_price_currency
  end

  def price_per_gram(metal)
    return @profile.price_per_gram(metal) unless status == :fresh

    BigDecimal(@quote.fetch(metal.to_s)) / BigDecimal(@quote.fetch("currencies").fetch(currency))
  end

  private
    def quote_status
      return :unavailable unless @quote
      return :unsupported unless @quote["currencies"].key?(@profile.user.family.currency)
      return :stale if [ @quote["metal_at"], @quote["fx_at"] ].min <= STALE_AFTER.ago.to_i

      :fresh
    end
end
