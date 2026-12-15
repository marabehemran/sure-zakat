require "test_helper"

class ZakatsControllerTest < ActionDispatch::IntegrationTest
  include EntriesTestHelper
  include ActiveJob::TestHelper

  setup do
    sign_in @user = users(:family_admin)
    @profile = zakat_profiles(:family_admin) # gold 100 per gram: nisab 8,500 USD
    @account = @user.family.accounts.create!(owner: @user, name: "Zakat savings", balance: 0, currency: "USD",
                                             accountable: Depository.new(subtype: "savings"))
    Balance.create!(account: @account, date: 400.days.ago.to_date, currency: "USD", balance: 10_000, start_cash_balance: 10_000)
  end

  test "shows due, paid and remaining from the user's balances" do
    get zakat_path

    assert_response :success
    assert_select "#zakat_due", text: "$250.00"
    assert_select "#zakat_paid", text: "$0.00"
    assert_select "#zakat_remaining", text: "$250.00"
  end

  test "a later rate gap shows the known completed hawls as a subtotal, never as the total" do
    @account.balances.first.update!(date: 800.days.ago.to_date)
    euro = @user.family.accounts.create!(owner: @user, name: "Euro savings", balance: 0, currency: "EUR",
                                         accountable: Depository.new(subtype: "savings"))
    Balance.create!(account: euro, date: 10.days.ago.to_date, currency: "EUR", balance: 1000, start_cash_balance: 1000)

    get zakat_path

    assert_response :success
    assert_select "#zakat_alerts", text: /Some Zakat figures are unavailable/
    assert_select "#zakat_alerts p", text: "Known zakat due so far, before payments: $500.00"
    assert_select "#zakat_due", count: 0
    assert_select "#zakat_remaining", count: 0
  end

  test "weighed gold without a price renders as price needed, with no amounts" do
    @profile.update!(gold_price_per_gram: nil, silver_price_per_gram: 2, nisab_basis: "silver")
    gold = @user.family.accounts.create!(owner: @user, name: "Gold bar", balance: 0, currency: "USD",
                                         accountable: OtherAsset.new(subtype: "gold_savings"))
    @profile.account_settings.create!(account: gold, weight_grams: 200, karat: 24)
    Balance.create!(account: gold, date: 400.days.ago.to_date, currency: "USD", balance: 1, start_cash_balance: 1)

    get zakat_path

    assert_response :success
    assert_select "#zakat_category_gold", text: /Price needed/
    assert_select "#zakat_explanation tr", text: /Gold bar/ do
      assert_select "p", text: /Enter today's gold or silver price per gram/
      assert_select "p", text: /No exchange rate found/, count: 0
    end
    assert_select "#zakat_alerts p", text: "Known zakat due so far, before payments: $250.00"
    assert_select "#zakat_due", count: 0
  end

  test "hanbali: unpriced weighed gold shows the earlier hawls once as known zakat, with the price message" do
    @profile.update!(madhhab: "hanbali", nisab_basis: "lowest", gold_price_per_gram: nil, silver_price_per_gram: 2)
    @account.balances.first.update!(date: 800.days.ago.to_date)
    gold = @user.family.accounts.create!(owner: @user, name: "Gold bar", balance: 0, currency: "USD",
                                         accountable: OtherAsset.new(subtype: "gold_savings"))
    @profile.account_settings.create!(account: gold, weight_grams: 200, karat: 24)
    Balance.create!(account: gold, date: 10.days.ago.to_date, currency: "USD", balance: 1, start_cash_balance: 1)

    get zakat_path

    assert_response :success
    assert_select "#zakat_alerts p", text: /Known zakat due so far, before payments/, count: 1
    assert_select "#zakat_alerts p", text: "Known zakat due so far, before payments: $500.00"
    assert_select "#zakat_alerts p", text: "Enter today's gold price per gram to calculate the total."
    assert_select "#zakat_due", count: 0
  end

  test "reading Zakat does not initialize categories" do
    assert_no_difference -> { @user.family.categories.count } do
      get zakat_path
      assert_response :success
    end
  end

  test "renaming the ILS payment category preserves the settled balance across visits" do
    @user.family.update!(currency: "ILS")
    @account.update!(currency: "ILS")
    @account.balances.first.update!(currency: "ILS", balance: 200_000, start_cash_balance: 200_000)
    category = Category.find_or_create_zakat!(@user.family)
    create_transaction(account: @account, currency: "ILS", amount: 2000, category: category)
    amounts = -> {
      result = Zakat::Calculator.new(user: @user, profile: @profile).result
      [ result.due, result.paid, result.remaining ]
    }
    assert_equal [ 5000, 2000, 3000 ], amounts.call
    patch category_path(category), params: { category: { name: "My Zakat Payments" } }
    assert_equal "My Zakat Payments", category.reload.name

    assert_no_difference -> { @user.family.categories.count } do
      2.times do
        get zakat_path
        assert_response :success
      end
    end
    assert_equal category, Category.find_or_create_zakat!(@user.family)
    assert_equal [ 5000, 2000, 3000 ], amounts.call
  end

  test "bulk deletion rolls back ordinary categories and their assignments if Zakat is protected" do
    family = @user.family
    primary = Category.find_or_create_zakat!(family)
    create_transaction(account: @account, category: primary, amount: 100)
    ordinary = categories(:food_and_drink)
    entry = create_transaction(account: @account, category: ordinary, amount: 50)
    ids = family.categories.order(:id).ids

    delete destroy_all_categories_path

    assert_response :redirect
    assert_equal I18n.t("models.category.protected_zakat"), flash[:alert]
    assert_equal ids, family.categories.reload.order(:id).ids
    assert_equal ordinary.id, entry.entryable.reload.category_id
  end

  test "general category updates cannot grant the Zakat role" do
    category = categories(:food_and_drink)
    patch category_path(category), params: { category: { name: "Grocer", zakat_role: "primary" } }
    assert_equal "Grocer", category.reload.name
    assert_nil category.zakat_role
  end

  test "a Zakat category payment lowers the remaining amount" do
    zakat = Category.find_or_create_zakat!(@user.family)
    create_transaction(account: @account, amount: 100, category: zakat, date: 2.days.ago.to_date)

    get zakat_path

    assert_select "#zakat_paid", text: "$100.00"
    assert_select "#zakat_remaining", text: "$150.00"
  end

  test "explains each account with its rule and source, and lists debts as not deducted" do
    get zakat_path

    assert_select "#zakat_explanation", text: /Zakat savings/
    assert_select "#zakat_explanation", text: /Cash and deposits count in full/
    assert_select "#zakat_explanation a[href='#{Zakat::Madhhab::Shafii::SOURCES[:seekersguidance_savings]}']"
    assert_select "#zakat_liabilities", text: /Not deducted \(Shafi'i\)/
  end

  test "shows the monthly breakdown and the rules section" do
    get zakat_path

    assert_select "#zakat_monthly tbody tr", count: 12
    assert_select "#zakat_rules"
  end

  test "asks for a price when none is entered" do
    @profile.update!(gold_price_per_gram: nil)

    get zakat_path

    assert_response :success
    assert_select "#zakat_alerts", text: /Enter today's gold price per gram/
  end

  test "works for a user without a profile" do
    sign_in users(:family_member)

    get zakat_path

    assert_response :success
    assert_select "h1", text: "Zakat"
  end

  test "update saves prices and the nisab basis" do
    patch zakat_path, params: { zakat_profile: { gold_price_per_gram: "120.5", nisab_basis: "silver", silver_price_per_gram: "1.5" } }

    assert_redirected_to zakat_path
    @profile.reload
    assert_equal 120.5, @profile.gold_price_per_gram
    assert_equal "silver", @profile.nisab_basis
  end

  test "update creates a profile for a user without one" do
    member = users(:family_member)
    sign_in member

    assert_difference -> { ZakatProfile.count }, 1 do
      patch zakat_path, params: { zakat_profile: { gold_price_per_gram: "100" } }
    end
    assert_equal 100, member.reload.zakat_profile.gold_price_per_gram
  end

  test "update rejects a negative price" do
    patch zakat_path, params: { zakat_profile: { gold_price_per_gram: "-1" } }

    assert_redirected_to zakat_path
    assert flash[:alert].present?
    assert_equal 100, @profile.reload.gold_price_per_gram
  end

  test "shows the sync banner while balances update" do
    Sync.create!(syncable: @account)

    get zakat_path

    assert_select "#zakat_alerts", text: /Balances are updating; figures may change/
  end

  test "no sync banner when nothing is syncing" do
    get zakat_path

    assert_select "#zakat_alerts", text: /Balances are updating/, count: 0
  end

  test "a user with no accounts sees the empty state and the settings" do
    sign_in users(:empty)

    get zakat_path

    assert_response :success
    assert_select "h2, p", text: "No accounts yet"
    assert_select "#zakat_settings form"
    assert_select "#zakat_explanation", count: 0
  end

  test "stored zero shows actionable price settings instead of confirmed totals" do
    @profile.update_column(:gold_price_per_gram, 0)

    get zakat_path

    assert_select "#zakat_alerts [role=status] a[href='#zakat_settings']"
    assert_select "#zakat_settings input[type=number][min='0.0001'][step='0.0001'][aria-describedby=zakat_prices_hint]", count: 2
    assert_select "input[name='zakat_profile[gold_price_per_gram]']" do |inputs|
      assert_predicate inputs.first["value"], :blank?
    end
    assert_select "#zakat_due, #zakat_remaining, #zakat_monthly", count: 0
    assert_select "h2", text: I18n.t("zakats.early_payment.title"), count: 0
    assert_select "#zakat_category_cash", text: /Price needed/
  end

  test "correcting an insolvent receivable in the account form never claims money was collected" do
    # Balances are built by the real create and edit forms plus the sync jobs,
    # since a sync rebuilds any balance row written by hand.
    perform_enqueued_jobs do
      post other_assets_path, params: { account: {
        name: "Old loan", balance: "5000", currency: "USD", accountable_type: "OtherAsset", subtype: "receivable",
        opening_balance_date: 400.days.ago.to_date.iso8601
      } }
    end
    receivable = @user.family.accounts.find_by!(name: "Old loan")
    @profile.account_settings.create!(account: receivable, debtor_status: "insolvent")

    perform_enqueued_jobs do
      patch other_asset_path(receivable), params: { account: { name: "Old loan", balance: "3000", currency: "USD" } }
    end
    assert_equal 3000, receivable.reload.balance

    get zakat_path

    assert_response :success
    alerts = css_select("#zakat_alerts").text.squish
    assert_includes alerts, "The balance of Old loan dropped by $2,000.00."
    assert_includes alerts, "If it was a correction or a write-off, there is nothing to do here."
    assert_no_match(/was collected/i, alerts)
    assert_no_match(/Pay zakat for the past years/i, alerts)
  end

  test "partial assessment labels the subtotal and keeps cash visible" do
    @profile.update!(silver_price_per_gram: nil)
    silver = @user.family.accounts.create!(owner: @user, name: "Silver", balance: 0, currency: "USD",
                                           accountable: OtherAsset.new(subtype: "silver_savings"))
    Balance.create!(account: silver, date: 400.days.ago.to_date, currency: "USD", balance: 1000, start_cash_balance: 1000)

    get zakat_path

    assert_select "#zakat_alerts", text: /Known zakat due so far.*\$250.00/m
    assert_select "#zakat_alerts", text: /silver price per gram/
    assert_select "#zakat_due, #zakat_remaining, #zakat_monthly", count: 0
    assert_select "#zakat_category_cash", text: /\$250.00/
    assert_select "#zakat_category_silver", text: /No zakat/, count: 0
  end

  test "zero and nonnumeric prices cannot replace saved prices" do
    patch zakat_path, params: { zakat_profile: { gold_price_per_gram: "0", silver_price_per_gram: "12abc" } }

    assert_redirected_to zakat_path
    assert_predicate flash[:alert], :present?
    assert_equal 100, @profile.reload.gold_price_per_gram
    assert_equal 1.2, @profile.silver_price_per_gram
  end

  test "picking Hanbali in the settings saves it with the lowest basis" do
    patch zakat_path, params: { zakat_profile: { madhhab: "hanbali", nisab_basis: "gold" } }

    assert_redirected_to zakat_path
    assert_equal "hanbali", @profile.reload.madhhab
    assert_equal "lowest", @profile.nisab_basis
  end

  test "the Hanbali page shows the combined card, deducted debts and the Hanbali rules" do
    @profile.update!(madhhab: "hanbali")

    get zakat_path

    assert_response :success
    assert_select "#zakat_category_combined", text: /All money combined \(Hanbali\)/
    assert_select "#zakat_liabilities", text: /Deducted \(Hanbali\)/
    assert_select "#zakat_rules", text: /Rules \(Hanbali\)/
    assert_select "select[name='zakat_profile[nisab_basis]'] option[value='lowest']"
  end

  test "the Hanbali limits say how new weighed gold and silver are read" do
    limit = /treated as bought with that money/

    get zakat_path
    assert_select "#zakat_rules", text: limit, count: 0

    @profile.update!(madhhab: "hanbali")
    get zakat_path
    assert_select "#zakat_rules li", text: limit
  end

  test "the Shafi'i settings do not offer the lowest basis" do
    get zakat_path

    assert_select "select[name='zakat_profile[madhhab]'] option[value='hanbali']"
    assert_select "select[name='zakat_profile[nisab_basis]'] option[value='lowest']", count: 0
  end

  test "the sidebar shows the Zakat link without the preview flag" do
    get root_path

    assert_select "a[href='#{zakat_path}']"
  end

  test "automatic prices change the assessment without changing manual inputs or calling HTTP during rendering" do
    with_env_overrides("METALS_DEV_API_KEY" => "fixture-secret") do
      request = stub_request(:get, "https://api.metals.dev/v1/latest")
        .with(query: { api_key: "fixture-secret", unit: "g", currency: "USD" })
        .to_return(body: {
          status: "success", currency: "USD", unit: "g", metals: { gold: 200, silver: 2 },
          currencies: { ILS: 0.25 }, timestamps: { metal: Time.current.iso8601, currency: Time.current.iso8601 }
        }.to_json)

      assert_enqueued_with(job: RefreshMetalPricesJob) do
        patch zakat_path, params: { zakat_profile: { price_mode: "automatic" } }
      end
      get zakat_path
      assert_select "[role=status]", text: /Automatic prices are not available/
      assert_select "#zakat_due", text: "$250.00"
      assert_not_requested request

      RefreshMetalPricesJob.perform_now
      get zakat_path
      assert_select "[role=status]", text: /Metals.Dev.*USD.*200.0000.*Last successful update/m
      assert_select "#zakat_due", text: "$0.00"
      assert_not_includes response.body, "fixture-secret"
      assert_equal 100, @profile.reload.gold_price_per_gram
      assert_equal 1.2, @profile.silver_price_per_gram

      travel 37.hours do
        get zakat_path
        assert_select "[role=status]", text: /over 36 hours old/
        assert_select "#zakat_due", text: "$250.00"
      end

      patch zakat_path, params: { zakat_profile: { price_mode: "manual" } }
      get zakat_path
      assert_select "#zakat_due", text: "$250.00"
      assert_select "select[name='zakat_profile[price_mode]'] option[selected][value=manual]"
      assert_requested request, times: 1
    end
  end

  test "automatic mode without a key or fallback leaves the total unavailable" do
    with_env_overrides("METALS_DEV_API_KEY" => nil) do
      @profile.update!(price_mode: "automatic", gold_price_per_gram: nil, silver_price_per_gram: nil)
      RefreshMetalPricesJob.perform_now
      get zakat_path

      assert_select "#zakat_due, #zakat_remaining", count: 0
      assert_select "#zakat_alerts", text: /cannot be calculated/
      assert_select "a[href='#zakat_settings']", minimum: 1
    end
  end

  test "manual conversion never fetches a missing exchange rate during rendering" do
    @profile.update!(price_currency: "ILS")
    ExchangeRate.expects(:find_or_fetch_rate).never
    get zakat_path
    assert_response :success
    assert_select "#zakat_alerts", text: /ILS → USD.*metal prices/m
    assert_select "#zakat_due", count: 0
  end

  test "unconverted payment leaves gross visible without a false remaining amount" do
    create_transaction(account: @account, amount: 100, currency: "ILS", category: Category.find_or_create_zakat!(@user.family))
    get zakat_path

    assert_response :success
    assert_select "#zakat_alerts", text: /ILS → USD.*payments/m
    assert_select "#zakat_due", text: "$250.00"
    assert_select "#zakat_remaining", text: "-"
    assert_select "#zakat_paid", text: "-"
  end

  test "wealth older than the window asks for the hawl start date until an older one is saved" do
    Balance.create!(account: @account, date: 1500.days.ago.to_date, currency: "USD", balance: 10_000, start_cash_balance: 10_000)
    get zakat_path

    assert_response :success
    assert_select "#zakat_start_unknown", text: /Cash/
    assert_select "#zakat_start_unknown a[href='#zakat_settings']"
    assert_select "#zakat_nearest_due_estimated"

    patch zakat_path, params: { zakat_profile: { hawl_start_date: 1500.days.ago.to_date.iso8601 } }
    get zakat_path

    assert_response :success
    assert_select "#zakat_start_unknown", count: 0
    assert_select "#zakat_nearest_due_estimated", count: 0
  end

  test "a hawl start date after today is rejected and the saved date is kept" do
    saved = 100.days.ago.to_date
    @profile.update!(hawl_start_date: saved)

    patch zakat_path, params: { zakat_profile: { hawl_start_date: (Date.current + 1).iso8601 } }

    assert_redirected_to zakat_path
    assert_match "cannot be after today", flash[:alert]
    assert_equal saved, @profile.reload.hawl_start_date

    get zakat_path
    assert_select "input[name='zakat_profile[hawl_start_date]'][max='#{Date.current.iso8601}']"
  end

  test "summary state: zakat left to pay" do
    get zakat_path

    assert_select "#zakat_status", text: "You still have $250.00 left to pay."
    assert_select "#zakat_status .privacy-sensitive", text: "$250.00"
    assert_select "#zakat_record_payment a.bg-inverse"
  end

  test "summary state: completed years fully paid" do
    create_transaction(account: @account, amount: 250, category: Category.find_or_create_zakat!(@user.family))
    get zakat_path

    assert_select "#zakat_status", text: "Your zakat for completed years ($250.00) is fully paid."
    assert_select "#zakat_remaining", text: "$0.00"
    assert_select "#zakat_record_payment a.bg-inverse", count: 0
  end

  test "summary state: nothing due yet while the hawl runs" do
    @account.balances.first.update!(date: 100.days.ago.to_date)
    get zakat_path

    assert_select "#zakat_status", text: I18n.t("zakats.summary.states.in_hawl")
    assert_select "#zakat_due", text: "$0.00"
  end

  test "summary state: nothing due below the nisab" do
    @account.balances.first.update!(balance: 1000, start_cash_balance: 1000)
    get zakat_path

    assert_select "#zakat_status", text: I18n.t("zakats.summary.states.below_nisab")
  end

  test "cash and trade below nisab alone but above together: the page never says below nisab" do
    @account.balances.first.update!(date: 100.days.ago.to_date, balance: 5000, start_cash_balance: 5000)
    get zakat_path
    assert_select "#zakat_category_cash", text: /Counted together with/, count: 0

    stock = @user.family.accounts.create!(owner: @user, name: "Shop stock", balance: 0, currency: "USD",
                                          accountable: OtherAsset.new(subtype: "inventory"))
    Balance.create!(account: stock, date: 100.days.ago.to_date, currency: "USD", balance: 5000, start_cash_balance: 5000)
    get zakat_path

    assert_select "#zakat_status", text: I18n.t("zakats.summary.states.in_hawl")
    assert_select "#zakat_category_cash", text: /Counted together with Trade goods for the nisab/
    assert_select "#zakat_category_trade", text: /Counted together with Cash for the nisab/
    %w[cash trade].each do |key|
      assert_select "#zakat_category_#{key}", text: /short of nisab/, count: 0
      assert_select "#zakat_category_#{key}", text: /Below nisab/, count: 0
    end
    assert_select "#zakat_early_payment", text: /\$250\.00/
  end

  test "summary state: due known but remaining unknown never implies zero" do
    create_transaction(account: @account, amount: 100, currency: "ILS", category: Category.find_or_create_zakat!(@user.family))
    get zakat_path

    assert_select "#zakat_status", text: "$250.00 is due, but we can't work out yet how much is left to pay."
    assert_select "#zakat_due", text: "$250.00"
    assert_select "#zakat_remaining", text: "-"
  end

  test "record a payment opens a new outflow with the renamed payment category and no amount" do
    category = Category.find_or_create_zakat!(@user.family)
    category.update!(name: "Sadaqah fund")
    get zakat_path

    link = css_select("#zakat_record_payment a").sole
    query = Rack::Utils.parse_query(URI.parse(link["href"]).query)
    assert_equal new_transaction_path, URI.parse(link["href"]).path
    assert_equal({ "nature" => "outflow", "category_id" => category.id }, query)
    assert_equal "modal", link["data-turbo-frame"]
    assert_select "#zakat_record_payment", text: /Sadaqah fund/
  end

  test "without a payment category the page shows a hint and creates none" do
    assert_no_difference -> { @user.family.categories.count } do
      get zakat_path
    end

    assert_response :success
    link = css_select("#zakat_record_payment a").sole
    assert_equal({ "nature" => "outflow" }, Rack::Utils.parse_query(URI.parse(link["href"]).query))
    assert_select "#zakat_record_payment", text: /#{Regexp.escape(I18n.t("zakats.summary.no_payment_category"))}/
  end

  test "the next due date shows about how much falls due then" do
    get zakat_path

    assert_select "#zakat_next_amount", text: "About $250.00 at today's value"
  end

  test "the Hanbali next amount is labeled before debts" do
    @profile.update!(madhhab: "hanbali")
    get zakat_path

    assert_select "#zakat_next_amount", text: /before debts/
  end

  test "summary state: no zakatable accounts" do
    @user.family.accounts.update_all(status: "disabled")
    @user.family.accounts.create!(owner: @user, name: "Family home", balance: 0, currency: "USD",
                                  accountable: Property.new(subtype: "single_family_home"))
    get zakat_path

    assert_response :success
    assert_select "#zakat_status", text: I18n.t("zakats.summary.states.nothing_zakatable")
    assert_select "#zakat_due, #zakat_remaining", count: 0
  end

  test "each rule shows its source link in the same cell, with no separate source column" do
    url = Zakat::Madhhab::Shafii::SOURCES[:seekersguidance_savings]
    get zakat_path

    assert_select "#zakat_explanation td", text: /Cash and deposits count in full/ do
      assert_select "a[href='#{url}']"
    end
    assert_select "#zakat_explanation th", text: /Source/i, count: 0
    assert_select "#zakat_liabilities td", text: /Not deducted/ do
      assert_select "a", minimum: 1
    end
  end

  test "the FX column shows only when an account uses another currency, and a missing rate still shows" do
    get zakat_path
    assert_select "#zakat_explanation th", text: /FX rate/i, count: 0

    euro = @user.family.accounts.create!(owner: @user, name: "Euro savings", balance: 0, currency: "EUR",
                                         accountable: Depository.new(subtype: "savings"))
    Balance.create!(account: euro, date: 10.days.ago.to_date, currency: "EUR", balance: 100, start_cash_balance: 100)
    get zakat_path

    assert_select "#zakat_explanation th", text: /FX rate/i
    assert_select "#zakat_explanation tr", text: /Euro savings/ do
      assert_select "td", text: "-"
      assert_select "td", text: /No exchange rate found/
    end
  end

  test "early payment, monthly breakdown and rules start closed" do
    get zakat_path

    %w[zakat_early_payment zakat_monthly_section zakat_rules].each do |id|
      assert_select "details##{id}"
      assert_select "details##{id}[open]", count: 0
      assert_select "details##{id} > summary h2"
    end
  end

  test "the breadcrumb says Zakat" do
    get zakat_path

    assert_select "[data-breadcrumbs]", text: /Zakat/
    assert_select "[data-breadcrumbs]", text: /Zakats/, count: 0
  end
end
