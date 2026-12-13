class Provider::MetalsDev < Provider
  def self.configured?
    ENV["METALS_DEV_API_KEY"].present?
  end

  def latest
    with_provider_response do
      fail_with(:missing_key) unless self.class.configured?

      response = client.get("/v1/latest", api_key: ENV.fetch("METALS_DEV_API_KEY"), currency: "USD", unit: "g")
      case response.status
      when 401, 403 then fail_with(:authentication)
      when 429 then fail_with(:rate_limit)
      when 200 then parse(response.body)
      else fail_with(:http_error)
      end
    end
  end

  private
    # No request logging, redirects or retries. The API authenticates via the query string.
    def client
      Faraday.new(url: "https://api.metals.dev") do |http|
        http.headers["Accept"] = "application/json"
        http.options.open_timeout = 3
        http.options.timeout = 8
        http.adapter :net_http
      end
    end

    def parse(body)
      data = JSON.parse(body, decimal_class: BigDecimal)
      fail_with(:invalid_response) unless data.is_a?(Hash) && data["status"] == "success" &&
        data["currency"] == "USD" && data["unit"] == "g"

      metal_time = timestamp(data.dig("timestamps", "metal"))
      fx_time = timestamp(data.dig("timestamps", "currency"))
      rates = data.fetch("currencies")
      fail_with(:invalid_response) unless rates.is_a?(Hash)

      # The response quotes USD per currency unit, including USD per shekel.
      currencies = {}
      rates.each do |code, rate|
        next unless code.match?(/\A[A-Z]{3}\z/) && positive?(rate)

        currencies[code] = rate.to_d.to_s("F")
      end

      {
        "gold" => price(data.dig("metals", "gold")),
        "silver" => price(data.dig("metals", "silver")),
        "metal_at" => metal_time, "fx_at" => fx_time,
        "currencies" => currencies.merge("USD" => "1")
      }
    end

    def timestamp(value)
      time = Time.zone.rfc3339(value)
      fail_with(:invalid_timestamp) unless time.between?(12.hours.ago, 5.minutes.from_now)

      time.to_i
    end

    def positive?(number)
      number.is_a?(Numeric) && number.finite? && number.positive?
    end

    def price(number)
      fail_with(:invalid_price) unless positive?(number)

      number.to_d.to_s("F")
    end

    def fail_with(code)
      raise Provider::Error.new("Metals.Dev request failed", failure_code: code)
    end

    # Neither HTTP exceptions nor parser messages are safe to forward.
    def default_error_transformer(error)
      code = case error
      when Provider::Error then error.failure_code
      when Faraday::TimeoutError then :timeout
      when Faraday::ConnectionFailed then error.cause.is_a?(Timeout::Error) ? :timeout : :network
      when Faraday::Error then :network
      else :invalid_response
      end
      Provider::Error.new("Metals.Dev request failed", failure_code: code)
    end
end
