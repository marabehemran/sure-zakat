module ZakatsHelper
  def zakat_money(amount, currency = @result.currency)
    return t("zakats.show.none") if amount.nil?

    format_money(Money.new(amount, currency))
  end

  def zakat_grams(grams)
    t("zakats.show.grams", grams: number_with_precision(grams || 0, precision: 2, strip_insignificant_zeros: true))
  end

  # A category's nisab or wealth: grams for gold and silver, nisab parts for
  # the combined card, money otherwise.
  def zakat_measure(category, amount)
    return t("zakats.show.none") if amount.nil?

    case category.unit
    when :grams then zakat_grams(amount)
    when :parts then t("zakats.show.parts", parts: number_with_precision(amount, precision: 3, strip_insignificant_zeros: true))
    else zakat_money(amount)
    end
  end

  def zakat_dates(date)
    return t("zakats.show.none") unless date

    t("zakats.show.both_dates", gregorian: format_date(date), hijri: Zakat::HijriDate.from_date(date).to_s)
  end

  def zakat_category_name(key)
    key ? t("zakats.categories.#{key}") : t("zakats.categories.exempt")
  end

  def zakat_percent(percent)
    number_to_percentage(percent, precision: 2, strip_insignificant_zeros: true)
  end

  def zakat_source_links(madhhab, source_key)
    urls = madhhab.source_urls(source_key)
    return tag.span(t("zakats.show.no_source"), class: "text-subdued") if urls.empty?

    safe_join(urls.each_with_index.map do |url, index|
      label = t("zakats.sources.#{source_key}")
      label = "#{label} (#{index + 1})" if urls.size > 1
      link_to(label, url, target: "_blank", rel: "noopener noreferrer", class: "underline text-link")
    end, ", ")
  end

  def zakat_fx_warning(gap)
    first = format_date(gap[:first])
    period = gap[:first] == gap[:last] ? first : t("zakats.alerts.fx_period", first: first, last: format_date(gap[:last]))
    t("zakats.alerts.fx_missing", from: gap[:from], to: gap[:to], period: period,
      purpose: t("zakats.alerts.fx_purpose.#{gap[:purpose]}"))
  end

  # The summary headline, with the amount where it is known.
  def zakat_summary_sentence(result)
    state = result.summary_state
    amount = { remaining: result.remaining, paid_up: result.due, remaining_unknown: result.due }[state]
    return t("zakats.summary.states.#{state}") unless amount

    t("zakats.summary.states.#{state}_html", amount: tag.span(zakat_money(amount), class: "privacy-sensitive tabular-nums"))
  end

  def zakat_status_pill(category)
    tone = case category.status
    when :due then :warning
    when :in_hawl then :info
    when :price_missing, :fx_missing then :error
    when :combined then :info
    else :neutral
    end
    render DS::Pill.new(label: t("zakats.statuses.#{category.status}"), tone: tone)
  end
end
