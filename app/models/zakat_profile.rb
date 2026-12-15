# One per user: zakat is owed by each person, not by the family as a whole.
class ZakatProfile < ApplicationRecord
  MADHHABS = %w[shafii hanbali].freeze
  NISAB_BASES = %w[gold silver lowest].freeze
  PRICE_MODES = %w[manual automatic].freeze

  attr_writer :price_mode

  belongs_to :user
  has_many :account_settings, class_name: "ZakatAccountSetting", inverse_of: :zakat_profile, dependent: :destroy

  # Switching madhhab without picking a basis takes the new madhhab's default
  # (gold for Shafi'i, lowest for Hanbali).
  before_validation :apply_madhhab_default_basis, if: -> { madhhab_changed? && !nisab_basis_changed? && madhhab.in?(MADHHABS) }

  validates :price_mode, inclusion: { in: PRICE_MODES }
  after_save :save_price_mode, if: -> { @price_mode && @price_mode != saved_price_mode }

  validates :user_id, uniqueness: true
  validates :madhhab, inclusion: { in: MADHHABS }
  validates :nisab_basis, inclusion: { in: NISAB_BASES }
  validate :nisab_basis_allowed_by_madhhab
  validates :gold_price_per_gram, :silver_price_per_gram, numericality: { greater_than: 0 }, allow_nil: true
  # A future start would make the hawl tracker skip every day and show a
  # confident zero.
  validate :hawl_start_date_not_in_future

  def price_mode
    @price_mode || saved_price_mode
  end

  # Older profiles may contain zero. Never use it as a price or prefill it in the form.
  def price_per_gram(metal)
    price = public_send("#{metal}_price_per_gram")
    price if price&.finite? && price.positive?
  end

  # Prices are entered in this currency; without one they are read as the family currency.
  def effective_price_currency
    price_currency.presence || user.family.currency
  end

  def madhhab_rules
    Zakat::Madhhab.for(madhhab)
  end

  private
    def saved_price_mode
      user&.preferences&.dig("zakat_price_mode") || "manual"
    end

    def save_price_mode
      user.with_locked_preferences { |prefs| prefs["zakat_price_mode"] = price_mode }
      RefreshMetalPricesJob.perform_later if price_mode == "automatic"
    end

    def apply_madhhab_default_basis
      self.nisab_basis = madhhab_rules.default_nisab_basis
    end

    def hawl_start_date_not_in_future
      errors.add(:hawl_start_date, :in_future) if hawl_start_date && hawl_start_date > Date.current
    end

    def nisab_basis_allowed_by_madhhab
      return unless madhhab.in?(MADHHABS) && nisab_basis.in?(NISAB_BASES)

      errors.add(:nisab_basis, :inclusion, value: nisab_basis) unless nisab_basis.in?(madhhab_rules.nisab_bases)
    end
end
