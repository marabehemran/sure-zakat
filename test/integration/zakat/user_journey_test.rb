require "test_helper"

# End-to-end journeys through real HTTP requests and the real background jobs
# (account sync, import, revert). Balances are never written directly: they
# come from the account form, transactions and imports, then the sync jobs.
#
# Shared numbers (documented rules, docs/zakat/SPEC.md and madhhab files):
#   gold 100 per gram  -> Shafi'i gold nisab = 85 g * 100 = 8,500
#   silver 1 per gram  -> silver nisab = 595 g * 1 = 595
#   Hanbali "lowest" nisab = min(8,500, 595) = 595
#   rate = 2.5%, hawl = one Hijri year (354 or 355 days)
class Zakat::UserJourneyTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @user = users(:empty)
    @family = @user.family
    sign_in @user
  end

  # 1. New user: empty page -> add a bank account -> set a gold price -> result.
  test "a new user goes from an empty page to a result" do
    get zakat_path
    assert_response :success
    assert_select "h2, p", text: "No accounts yet"

    account = create_savings(name: "Journey savings", balance: 10_000, opened: 400.days.ago.to_date)
    assert_equal 10_000, account.reload.balance

    get zakat_path
    assert_response :success
    assert_select "#zakat_alerts", text: /Enter today's gold price per gram/

    patch zakat_path, params: { zakat_profile: { gold_price_per_gram: "100" } }
    assert_redirected_to zakat_path

    # 10,000 held for 400 days (> one Hijri year), 10,000 >= 8,500 nisab
    # -> 10,000 * 2.5% = 250 due, nothing paid.
    assert_amounts due: "$250.00", paid: "$0.00", remaining: "$250.00"
  end

  # 2. Backdated transaction: create, edit, delete.
  test "a backdated transaction changes the result when created, edited and deleted" do
    set_prices
    account = create_savings(name: "Journey savings", balance: 8_000, opened: 400.days.ago.to_date)

    # 8,000 < 8,500 nisab -> nothing due.
    assert_amounts due: "$0.00", remaining: "$0.00"

    in_jobs do
      post transactions_path, params: { entry: {
        account_id: account.id, name: "Old salary", date: 390.days.ago.to_date.iso8601,
        amount: "2000", currency: "USD", nature: "inflow", entryable_type: "Transaction", entryable_attributes: { category_id: "" }
      } }
    end
    entry = account.entries.find_by!(name: "Old salary")

    # 8,000 + 2,000 = 10,000 from 390 days ago, hawl complete 36 days ago
    # -> 10,000 * 2.5% = 250.
    assert_amounts due: "$250.00", remaining: "$250.00"

    in_jobs do
      patch transaction_path(entry), params: { entry: { amount: "3000", nature: "inflow" } }
    end

    # 8,000 + 3,000 = 11,000 -> 11,000 * 2.5% = 275.
    assert_amounts due: "$275.00", remaining: "$275.00"

    in_jobs { delete transaction_path(entry) }

    # Back to 8,000 < 8,500 -> nothing due.
    assert_amounts due: "$0.00", remaining: "$0.00"
  end

  # 3. CSV import of older transactions, then revert.
  test "importing older transactions changes the result and reverting restores it" do
    set_prices
    account = create_savings(name: "Journey savings", balance: 8_000, opened: 400.days.ago.to_date)
    assert_amounts due: "$0.00", remaining: "$0.00"

    post imports_path, params: { import: { type: "TransactionImport" } }
    import = @family.imports.order(:created_at).last
    csv = "date,amount,name\n#{390.days.ago.to_date.iso8601},2000,Old salary\n"
    patch import_upload_path(import), params: { import: { raw_file_str: csv, col_sep: ",", account_id: account.id } }
    patch import_configuration_path(import), params: { import: {
      date_col_label: "date", date_format: "%Y-%m-%d", amount_col_label: "amount", name_col_label: "name",
      signage_convention: "inflows_positive", number_format: "1,234.56"
    } }
    assert import.reload.publishable?, "import should be ready to publish"

    in_jobs { post publish_import_path(import) }
    assert import.reload.complete?, "import status: #{import.status} #{import.error}"
    assert_equal 1, account.entries.where(import: import).count

    # Same as the manual case: 10,000 from 390 days ago -> 250.
    assert_amounts due: "$250.00", remaining: "$250.00"

    in_jobs { put revert_import_path(import) }
    assert_equal "pending", import.reload.status
    assert_equal 0, account.entries.where(name: "Old salary").count

    # Back to 8,000 < 8,500 -> nothing due.
    assert_amounts due: "$0.00", remaining: "$0.00"
  end

  # 4. Record a payment through the link on the Zakat page, then delete it.
  test "a payment recorded from the page lowers remaining and deleting it restores it" do
    create_savings(name: "Journey savings", balance: 10_000, opened: 400.days.ago.to_date)
    set_prices # saving settings creates the payment category
    account = @family.accounts.find_by!(name: "Journey savings")
    assert_amounts due: "$250.00", paid: "$0.00", remaining: "$250.00"

    get zakat_path
    href = css_select("#zakat_record_payment a").sole["href"]
    query = Rack::Utils.parse_query(URI.parse(href).query)
    get href
    assert_response :success

    in_jobs do
      post transactions_path, params: { entry: {
        account_id: account.id, name: "Zakat paid", date: Date.current.iso8601, amount: "100", currency: "USD",
        nature: query["nature"], entryable_type: "Transaction", entryable_attributes: { category_id: query["category_id"] }
      } }
    end
    payment = account.entries.find_by!(name: "Zakat paid")
    assert_equal query["category_id"], payment.transaction.category_id

    # Due stays 250 (balance on the due date); paid 100 -> remaining 150.
    assert_amounts due: "$250.00", paid: "$100.00", remaining: "$150.00"

    in_jobs { delete transaction_path(payment) }

    # Payment gone -> paid 0, remaining 250.
    assert_amounts due: "$250.00", paid: "$0.00", remaining: "$250.00"
  end

  # 5. Shafi'i -> Hanbali -> Shafi'i with a liability present.
  test "switching madhhab with a debt gives each school's result and returns unchanged" do
    set_prices
    create_savings(name: "Journey savings", balance: 10_000, opened: 400.days.ago.to_date)
    in_jobs do
      post credit_cards_path, params: { account: {
        name: "Journey card", balance: 3_000, currency: "USD", accountable_type: "CreditCard",
        opening_balance_date: 100.days.ago.to_date.iso8601, accountable_attributes: { available_credit: 5000 }
      } }
    end
    assert_equal 3_000, @family.accounts.find_by!(name: "Journey card").balance

    # Shafi'i: debts never deducted -> 10,000 * 2.5% = 250.
    assert_amounts due: "$250.00", paid: "$0.00", remaining: "$250.00"
    shafii_before = amounts_text

    patch zakat_path, params: { zakat_profile: { madhhab: "hanbali" } }
    assert_equal "lowest", @user.reload.zakat_profile.nisab_basis

    # Hanbali: due date is 400 - 354 = 46 days ago; the card (opened 100 days
    # ago) owes 3,000 then -> 10,000 - 3,000 = 7,000 >= 595 -> 7,000 * 2.5% = 175.
    assert_amounts due: "$175.00", paid: "$0.00", remaining: "$175.00"
    assert_select "#zakat_liabilities", text: /Deducted \(Hanbali\)/

    patch zakat_path, params: { zakat_profile: { madhhab: "shafii" } }
    assert_equal "gold", @user.reload.zakat_profile.nisab_basis

    assert_amounts due: "$250.00", paid: "$0.00", remaining: "$250.00"
    assert_equal shafii_before, amounts_text
  end

  # 6. Another family, and a family member without access.
  test "another family and a member without access see none of it and cannot change settings" do
    set_prices
    account = create_savings(name: "Journey savings", balance: 10_000, opened: 400.days.ago.to_date)
    assert_amounts due: "$250.00", remaining: "$250.00"
    profile_before = @user.zakat_profile.reload.attributes

    outsider = users(:family_admin) # dylan_family
    member = @family.users.create!(first_name: "No", last_name: "Access", email: "no-access-zakat@example.com",
                                   password: user_password_test, role: "member", onboarded_at: 1.day.ago)

    [ outsider, member ].each do |other|
      sign_in other
      get zakat_path
      assert_response :success
      assert_no_match "Journey savings", response.body, "#{other.email} sees the account"
      assert_select "#zakat_explanation", text: /Journey savings/, count: 0

      assert_no_difference -> { ZakatAccountSetting.count } do
        patch zakat_account_setting_path(account), params: { zakat_account_setting: { withdrawable: "true", intent: "trade" } }
      end
      assert_response :not_found

      # Saving their own settings must not touch the owner's profile.
      patch zakat_path, params: { zakat_profile: { gold_price_per_gram: "1", madhhab: "hanbali" } }
    end

    sign_in @user
    assert_equal profile_before.except("updated_at"), @user.zakat_profile.reload.attributes.except("updated_at")
    assert_amounts due: "$250.00", remaining: "$250.00"
  end

  private
    # Jobs run after the request, as in production. Running them inline inside
    # a request would reset Current mid-request (the job executor clears it).
    # Repeats because a sync can queue child syncs.
    def in_jobs
      yield
      10.times do
        break if enqueued_jobs.empty?
        perform_enqueued_jobs
      end
      assert_empty enqueued_jobs, "jobs still queued"
    end

    def create_savings(name:, balance:, opened:)
      in_jobs do
        post depositories_path, params: { account: {
          name: name, balance: balance, currency: "USD", accountable_type: "Depository",
          opening_balance_date: opened.iso8601, accountable_attributes: { subtype: "savings" }
        } }
      end
      @family.accounts.find_by!(name: name)
    end

    def set_prices
      patch zakat_path, params: { zakat_profile: { gold_price_per_gram: "100", silver_price_per_gram: "1" } }
      assert_redirected_to zakat_path
    end

    def assert_amounts(due:, remaining:, paid: nil)
      get zakat_path
      assert_response :success
      assert_select "#zakat_due", text: due
      assert_select "#zakat_paid", text: paid if paid
      assert_select "#zakat_remaining", text: remaining
    end

    def amounts_text
      %w[#zakat_due #zakat_paid #zakat_remaining].map { |id| css_select(id).text.strip }
    end
end
