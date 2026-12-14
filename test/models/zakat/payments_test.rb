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

  test "primary and legacy payments combine without counting a reused default name" do
    @category.update!(name: "Annual giving")
    other = @user.family.categories.create!(name: "Zakat", color: "#123456")
    legacy = @user.family.categories.create!(name: "Prior payments", color: "#123456", zakat_role: "legacy")
    create_transaction(account: @account, category: @category, amount: 1000)
    create_transaction(account: @account, category: legacy, amount: 500)
    create_transaction(account: @account, category: other, amount: 900)
    assert_settlement(1500)
    assert_equal @category, Category.find_or_create_zakat!(@user.family)
  end

  test "deleting the last empty role cannot turn ordinary transactions into Zakat payments" do
    @category.update!(name: "Annual giving")
    ordinary = @user.family.categories.create!(name: "Zakat", color: "#123456")
    create_transaction(account: @account, category: ordinary, amount: 500)

    @category.destroy!
    assert_empty @user.family.categories.zakat
    assert_settlement(0)
  end

  test "an ordinary expense named Zakat after primary deletion stays outside settlement" do
    @category.destroy!
    assert_empty @user.family.categories.zakat
    ordinary = @user.family.categories.create!(name: "Zakat", color: "#123456")
    assert_nil ordinary.zakat_role
    create_transaction(account: @account, category: ordinary, amount: 500)

    result = Zakat::Calculator.new(user: @user, profile: @profile).result
    assert_equal 2500, result.due
    assert_equal [ 0, 0, 2500 ], [ result.paid, result.monthly.last.paid, result.remaining ]
  end

  test "deletion cannot uncategorize a recognized payment" do
    entry = create_transaction(account: @account, category: @category, amount: 100)
    assert_not @category.destroy
    assert_equal @category.id, entry.entryable.reload.category_id
  end

  test "merging a paid category into an ordinary category cannot lose payments" do
    entry = create_transaction(account: @account, category: @category, amount: 100)
    target = @user.family.categories.create!(name: "Shopping", color: "#123456")
    merger = Category::Merger.new(family: @user.family, source_categories: [ @category ], target_category: target)
    assert_raises(ActiveRecord::RecordInvalid) { merger.merge! }
    assert_equal @category.id, entry.entryable.reload.category_id
  end

  test "an unresolved category counts through rename until explicitly reviewed as ordinary" do
    candidate = @user.family.categories.create!(name: "Old category", color: "#123456")
    candidate.update_column(:zakat_role, "unresolved") # Simulate the migration.
    create_transaction(account: @account, category: candidate, amount: 200)
    candidate.update!(name: "Reviewed category")
    entry = create_transaction(account: @account, category: candidate, amount: 300)
    assert_settlement(500)

    @user.family.categories.find(candidate.id).update!(zakat_role: nil)
    assert_equal candidate.id, entry.entryable.reload.category_id
    assert_settlement(0)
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
