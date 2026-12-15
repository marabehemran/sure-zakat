require "test_helper"

class ZakatProfileTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_member)
  end

  test "defaults to the Shafi'i madhhab and the gold nisab" do
    profile = ZakatProfile.create!(user: @user)

    assert_equal "shafii", profile.madhhab
    assert_equal "gold", profile.nisab_basis
  end

  test "a user has at most one profile" do
    duplicate = ZakatProfile.new(user: users(:family_admin))

    assert_not duplicate.valid?
    assert_includes duplicate.errors.attribute_names, :user_id
  end

  test "the database also enforces one profile per user" do
    assert_raises ActiveRecord::RecordNotUnique do
      ZakatProfile.new(user: users(:family_admin)).save!(validate: false)
    end
  end

  test "rejects an unknown nisab basis and madhhab" do
    profile = ZakatProfile.new(user: @user, nisab_basis: "copper", madhhab: "other")

    assert_not profile.valid?
    assert_includes profile.errors.attribute_names, :nisab_basis
    assert_includes profile.errors.attribute_names, :madhhab
  end

  test "accepts Hanbali with the lowest basis by default" do
    profile = ZakatProfile.create!(user: @user, madhhab: "hanbali")

    assert_equal "lowest", profile.nisab_basis
  end

  test "the lowest basis is Hanbali only" do
    profile = ZakatProfile.new(user: @user, nisab_basis: "lowest")

    assert_not profile.valid?
    assert_includes profile.errors.attribute_names, :nisab_basis
  end

  test "switching madhhab takes its default basis unless one is picked" do
    profile = ZakatProfile.create!(user: @user)

    profile.update!(madhhab: "hanbali")
    assert_equal "lowest", profile.nisab_basis

    profile.update!(madhhab: "shafii")
    assert_equal "gold", profile.nisab_basis

    profile.update!(madhhab: "hanbali", nisab_basis: "silver")
    assert_equal "silver", profile.nisab_basis
  end

  test "the database accepts the lowest basis" do
    profile = ZakatProfile.create!(user: @user, madhhab: "hanbali")

    assert_equal "lowest", profile.reload.nisab_basis
  end

  test "rejects a hawl start date after today" do
    profile = ZakatProfile.new(user: @user, hawl_start_date: Date.current + 1)

    assert_not profile.valid?
    assert_includes profile.errors[:hawl_start_date], "cannot be after today"

    profile.hawl_start_date = Date.current
    assert profile.valid?
    profile.hawl_start_date = nil
    assert profile.valid?
  end

  test "rejects negative metal prices" do
    profile = ZakatProfile.new(user: @user, gold_price_per_gram: -1, silver_price_per_gram: -1)

    assert_not profile.valid?
    assert_includes profile.errors.attribute_names, :gold_price_per_gram
    assert_includes profile.errors.attribute_names, :silver_price_per_gram
  end

  test "rejects zero and malformed metal prices before decimal casting" do
    [ "0", "0.0000", "0.00001", "invalid", "12abc" ].each do |input|
      profile = ZakatProfile.new(user: @user, gold_price_per_gram: input, silver_price_per_gram: input)

      assert_not profile.valid?, input
      assert_includes profile.errors.attribute_names, :gold_price_per_gram
      assert_includes profile.errors.attribute_names, :silver_price_per_gram
    end
  end

  test "metal prices retain four decimal places and can be cleared" do
    profile = ZakatProfile.create!(user: @user, gold_price_per_gram: "100.1234", silver_price_per_gram: "0.0001")
    assert_equal BigDecimal("100.1234"), profile.reload.gold_price_per_gram
    assert_equal BigDecimal("0.0001"), profile.silver_price_per_gram

    profile.update!(gold_price_per_gram: "", silver_price_per_gram: " ")
    assert_nil profile.reload.gold_price_per_gram
    assert_nil profile.silver_price_per_gram
  end

  test "price currency falls back to the family currency" do
    profile = ZakatProfile.new(user: @user)
    assert_equal @user.family.currency, profile.effective_price_currency

    profile.price_currency = "EUR"
    assert_equal "EUR", profile.effective_price_currency
  end

  test "user has one zakat profile" do
    assert_equal zakat_profiles(:family_admin), users(:family_admin).zakat_profile
  end

  test "destroying the profile removes its account settings" do
    profile = zakat_profiles(:family_admin)

    assert_difference -> { ZakatAccountSetting.count }, -profile.account_settings.count do
      profile.destroy!
    end
  end
end
