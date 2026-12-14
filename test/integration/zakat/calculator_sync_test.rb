require "test_helper"

# Full flow from saved records to the zakat result: entries are saved, balances
# are rebuilt the way an account sync does, and the calculator reads them.
class Zakat::CalculatorSyncTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:empty)
    @family = @user.family
    @profile = ZakatProfile.create!(user: @user, gold_price_per_gram: 100)
    @account = @family.accounts.create!(owner: @user, name: "Checking", balance: 0, currency: "USD",
                                        accountable: Depository.new(subtype: "checking"))
    create_valuation(account: @account, amount: 8000, date: 400.days.ago.to_date, kind: "opening_anchor")
    sync(@account)
  end

  # Spec test 11
  test "a backdated deposit plus sync changes the result" do
    assert_equal 0, result.due, "8,000 is below the 8,500 nisab"

    create_transaction(account: @account, amount: -2000, date: 390.days.ago.to_date, name: "Old salary")
    sync(@account)

    assert_equal 10_000, result.category(:cash).wealth_today
    assert_equal 390.days.ago.to_date, result.category(:cash).hawl_start
    assert_equal 250, result.due
  end

  test "a backdated withdrawal plus sync breaks the hawl" do
    create_transaction(account: @account, amount: -2000, date: 390.days.ago.to_date, name: "Old salary")
    sync(@account)
    assert_equal 250, result.due

    create_transaction(account: @account, amount: 1600, date: 100.days.ago.to_date, name: "Rent")
    create_transaction(account: @account, amount: -1600, date: 99.days.ago.to_date, name: "Refund")
    sync(@account)

    assert_equal 99.days.ago.to_date, result.category(:cash).hawl_start
    assert_equal 0, result.due
  end

  # Spec test 17, through real entries and a sync
  test "paying with the Zakat category lowers the remaining amount" do
    create_transaction(account: @account, amount: -2000, date: 390.days.ago.to_date, name: "Old salary")
    zakat = Category.find_or_create_zakat!(@family)
    create_transaction(account: @account, amount: 100, date: 2.days.ago.to_date, category: zakat, name: "Zakat")
    sync(@account)

    assert_equal 100, result.paid
    assert_equal 150, result.remaining, "2.5% of 10,000 on the due date minus 100 paid later"
  end

  # Spec test 12
  test "another member's unshared account never appears" do
    admin = users(:family_admin)
    other = users(:family_member)
    private_account = admin.family.accounts.create!(owner: other, name: "Private savings", balance: 0, currency: "USD",
                                                    accountable: Depository.new(subtype: "savings"))
    Balance.create!(account: private_account, date: 400.days.ago.to_date, currency: "USD", balance: 50_000, start_cash_balance: 50_000)

    accounts = Zakat::Calculator.new(user: admin).result.line_items.map(&:account)
    assert_not_includes accounts, private_account
    assert_includes Zakat::Calculator.new(user: other).result.line_items.map(&:account), private_account
  end

  test "a setting for another member's unshared account is rejected" do
    admin = users(:family_admin)
    private_account = admin.family.accounts.create!(owner: users(:family_member), name: "Private", balance: 0, currency: "USD",
                                                    accountable: Depository.new(subtype: "savings"))
    setting = zakat_profiles(:family_admin).account_settings.build(account: private_account, withdrawable: true)

    assert_not setting.valid?
    assert_includes setting.errors.details[:account], { error: :invalid }
  end

  private
    def sync(account)
      Balance::Materializer.new(account.reload, strategy: :forward).materialize_balances
    end

    def result
      Zakat::Calculator.new(user: @user, profile: @profile.reload).result
    end
end
