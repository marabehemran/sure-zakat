require "test_helper"

class Zakat::PaymentsTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:empty)
    @category = Category.find_or_create_zakat!(@user.family)
    @account = checking(@user)
    @profile = ZakatProfile.create!(user: @user, gold_price_per_gram: 100)
    Balance.create!(account: @account, currency: "USD", date: Date.current - 400,
                    balance: 100_000, start_cash_balance: 100_000)
  end

  test "only settled payments and refunds affect monthly and outstanding amounts" do
    payment = create_transaction(account: @account, category: @category, amount: 2500)
    payment.entryable.update!(extra: { plaid: { pending: true } })
    assert_settlement(0)

    payment.entryable.update!(extra: { plaid: { pending: false } })
    assert_settlement(2500)

    refund = create_transaction(account: @account, category: @category, amount: -500)
    refund.entryable.update!(extra: { simplefin: { pending: true } })
    assert_settlement(2500)

    refund.entryable.update!(extra: { simplefin: { pending: false } })
    assert_settlement(2000)
  end

  test "a pending copy and excluded entries do not duplicate a posted payment" do
    create_transaction(account: @account, category: @category, amount: 2500)
    copy = create_transaction(account: @account, category: @category, amount: 2500)
    copy.entryable.update!(extra: { plaid: { pending: true } })
    create_transaction(account: @account, category: @category, amount: 500, excluded: true)
    assert_settlement(2500)
  end

  test "pending foreign payments do not require settlement exchange rates" do
    payment = create_transaction(account: @account, category: @category, amount: 100, currency: "ILS")
    payment.entryable.update!(extra: { plaid: { pending: true } })
    assert_settlement(0)
  end

  test "other categories, families and accounts outside personal finances are ignored" do
    other = users(:family_admin)
    unrelated = @user.family.categories.create!(name: "Charity", color: "#0f766e")
    create_transaction(account: @account, category: unrelated, amount: 300)
    create_transaction(account: checking(other), category: Category.find_or_create_zakat!(other.family), amount: 400)
    restricted = checking(users(:sure_support_staff))
    assert_not @user.finance_accounts.exists?(restricted.id)
    create_transaction(account: restricted, category: @category, amount: 500)
    create_transaction(account: @account, category: @category, amount: 100)
    assert_settlement(100)
  end

  test "changing interface locale retains payments in the original default category" do
    create_transaction(account: @account, category: @category, amount: 100)
    I18n.with_locale(:fr) do
      assert_equal @category, Category.find_or_create_zakat!(@user.family)
      assert_settlement(100)
    end
  end

  private
    def checking(owner)
      owner.family.accounts.create!(owner: owner, name: "Savings #{owner.id}", currency: "USD", balance: 0,
                                    accountable: Depository.new(subtype: "checking"))
    end

    def assert_settlement(paid)
      result = Zakat::Calculator.new(user: @user, profile: @profile).result
      assert_equal :complete, result.status
      assert_equal 2500, result.due
      assert_equal paid, result.paid
      assert_equal paid, result.monthly.last.paid
      assert_equal 2500 - paid, result.remaining
      assert_equal 0, result.advance_credit
    end
end
