class RefreshMetalPricesJob < ApplicationJob
  queue_as :scheduled

  def perform
    return unless Provider::MetalsDev.configured?
    return unless User.where("preferences @> ?", { zakat_price_mode: "automatic" }.to_json).exists?

    Zakat::MetalPrices.refresh
  end
end
