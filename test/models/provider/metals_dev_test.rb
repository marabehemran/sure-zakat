require "test_helper"

class Provider::MetalsDevTest < ActiveSupport::TestCase
  setup do
    @body = {
      status: "success", currency: "USD", unit: "g",
      timestamps: { metal: Time.current.iso8601, currency: Time.current.iso8601 },
      metals: { gold: 100.1234, silver: 1.2345 }, currencies: { ILS: 0.25 }
    }
  end

  test "requests both metals in grams in one call and preserves decimal prices" do
    request = endpoint.to_return(body: @body.to_json)
    result = fetch
    assert result.success?
    assert_equal "100.1234", result.data["gold"]
    assert_equal "1.2345", result.data["silver"]
    assert_equal "0.25", result.data["currencies"]["ILS"]
    assert_requested request, times: 1
  end

  test "no credential makes no request" do
    request = endpoint.to_return(body: @body.to_json)
    with_env_overrides("METALS_DEV_API_KEY" => nil) do
      assert_equal :missing_key, Provider::MetalsDev.new.latest.error.failure_code
    end
    assert_not_requested request
  end

  test "rejects invalid metadata and malformed JSON without retaining the response" do
    [ { status: "error" }, { currency: "EUR" }, { unit: "toz" }, { currencies: nil } ].each do |attributes|
      endpoint.to_return(body: @body.merge(attributes).to_json)
      assert_equal :invalid_response, fetch.error.failure_code
    end
    endpoint.to_return(body: "invalid fixture-secret")
    assert_safe_error(fetch, :invalid_response)
  end

  test "rejects missing malformed future or old timestamps for either series" do
    %i[metal currency].each do |key|
      [ nil, "bad", 1.hour.from_now.iso8601, 13.hours.ago.iso8601 ].each do |time|
        endpoint.to_return(body: @body.deep_merge(timestamps: { key => time }).to_json)
        assert_not fetch.success?
      end
    end
  end

  test "never accepts a partial price pair or nonpositive prices" do
    %i[gold silver].each do |metal|
      [ nil, 0, -1, "1x" ].each do |price|
        endpoint.to_return(body: @body.deep_merge(metals: { metal => price }).to_json)
        assert_equal :invalid_price, fetch.error.failure_code
      end
    end
  end

  test "authentication quota and HTTP errors are sanitized" do
    { 401 => :authentication, 403 => :authentication, 429 => :rate_limit, 500 => :http_error }.each do |status, code|
      endpoint.to_return(status: status, body: "fixture-secret")
      assert_safe_error(fetch, code)
    end
  end

  test "timeouts and network errors are sanitized without retry" do
    request = endpoint.to_timeout
    assert_safe_error(fetch, :timeout)
    assert_requested request, times: 1
    endpoint.to_raise(Faraday::ConnectionFailed.new("fixture-secret"))
    assert_safe_error(fetch, :network)
  end

  private
    def endpoint
      stub_request(:get, "https://api.metals.dev/v1/latest")
        .with(query: { api_key: "fixture-secret", unit: "g", currency: "USD" })
    end

    def fetch
      with_env_overrides("METALS_DEV_API_KEY" => "fixture-secret") { Provider::MetalsDev.new.latest }
    end

    def assert_safe_error(result, code)
      assert_not result.success?
      assert_equal code, result.error.failure_code
      assert_nil result.error.details
      assert_not_includes result.error.as_json.to_json, "fixture-secret"
    end
end
