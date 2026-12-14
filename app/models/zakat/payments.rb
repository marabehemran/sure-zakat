# One ledger for settlement and the monthly table. Only convert entries in
# requested periods, keeping refunds signed and unknown totals unavailable.
class Zakat::Payments
  def initialize(user:, window:, converter:)
    @converter = converter
    # Include pre-migration payments awaiting review without creating a default.
    category_ids = user.family.categories.zakat.select(:id)
    @entries = Entry.excluding_pending
      .where(account_id: user.finance_accounts.select(:id), entryable_type: "Transaction", excluded: false)
      .where(entryable_id: Transaction.where(category_id: category_ids).select(:id))
      .where(date: window)
      .pluck(:date, :amount, :currency)
  end

  def total(period)
    amounts = @entries.select { |date, _, _| period.cover?(date) }.map do |date, amount, currency|
      @converter.convert(amount, currency, date, purpose: :payment)
    end
    amounts.sum(0.to_d) unless amounts.include?(nil)
  end
end
