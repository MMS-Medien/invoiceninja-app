import AppIntents
import SwiftUI
import WidgetKit

/// Needs attention. Small, medium and the lock screen say the money brief
/// (docs/money-brief.md): who to remind today, and a tap opens it. Large is
/// the in-app band at a glance: past-due invoices first, then those due
/// within a week, or "Nothing past due" and the next invoice due; each row
/// opens its invoice. Every size draws the invoices for a user without the
/// brief.
@available(iOS 17.0, macOS 14.0, *)
struct AttentionWidget: Widget {
  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: WidgetFiles.kindAttention, intent: AttentionConfigIntent.self,
      provider: AttentionProvider()
    ) { entry in
      AttentionWidgetView(entry: entry)
        .containerBackground(WidgetColor.background, for: .widget)
        .tint(WidgetColor.brand)
    }
    .configurationDisplayName("Needs attention")
    .description("Remind clients about past-due invoices and see what's due this week. Tap one to open it.")
    .supportedFamilies(Self.families)
  }

  /// The lock screen says counts only: no name, no amount.
  static var families: [WidgetFamily] {
    #if os(iOS)
      [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular]
    #else
      [.systemSmall, .systemMedium, .systemLarge]
    #endif
  }
}

@available(iOS 17.0, macOS 14.0, *)
struct AttentionEntry: TimelineEntry {
  var date: Date
  var snapshot: WidgetSnapshot?
  var config: AttentionConfigIntent
  var relevance: TimelineEntryRelevance?
}

@available(iOS 17.0, macOS 14.0, *)
struct AttentionProvider: AppIntentTimelineProvider {
  func placeholder(in context: Context) -> AttentionEntry {
    AttentionEntry(date: .now, snapshot: SampleSnapshot.value, config: AttentionConfigIntent())
  }

  func snapshot(for config: AttentionConfigIntent, in context: Context) async -> AttentionEntry {
    let s = context.isPreview ? SampleSnapshot.value : WidgetSnapshot.load()
    return AttentionEntry(date: .now, snapshot: s, config: config)
  }

  func timeline(for config: AttentionConfigIntent, in context: Context) async -> Timeline<AttentionEntry> {
    let now = Date()
    let s = WidgetSnapshot.load()
    // The rows are a top few; the count is the whole of it.
    let figures = s?.company(config.company?.id ?? "")?.figures
    let late = figures?.brief?.toRemind ?? figures?.outstanding?.pastDueCount ?? 0
    let entry = AttentionEntry(
      date: now, snapshot: s, config: config,
      relevance: late > 0 ? TimelineEntryRelevance(score: Float(min(late, 10))) : nil)
    return Timeline(entries: [entry], policy: .after(nextWidgetBoundary(s, now: now)))
  }
}

@available(iOS 17.0, macOS 14.0, *)
struct AttentionWidgetView: View {
  var entry: AttentionEntry
  @Environment(\.widgetFamily) private var systemFamily
  @Environment(\.drawnFamily) private var drawnFamily
  private var family: WidgetFamily { drawnFamily ?? systemFamily }
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let companyId = entry.config.company?.id ?? ""
    if let message = widgetStateMessage(entry.snapshot, companyId: companyId, needsFigures: true) {
      WidgetMessageView(text: message.text, symbol: message.symbol).widgetURL(message.url)
    } else if let s = entry.snapshot, let company = s.company(companyId) {
      if company.figures?.attention == nil && company.figures?.brief == nil {
        // Not loaded is not "nothing past due".
        WidgetMessageView(text: notLoadedText(s, company))
          .widgetURL(WidgetLink.url("/dashboard", company: company.id))
      } else {
        familyContent(s, company)
          .widgetDirection(s)
          .foregroundStyle(.primary)
          .widgetURL(WidgetLink.url(tapRoute(company), company: company.id))
      }
    }
  }

  /// The brief where this size says it, else the invoices it lists.
  private func tapRoute(_ company: WidgetSnapshot.Company) -> String {
    if family != .systemLarge && company.figures?.brief != nil { return "/brief" }
    return (company.figures?.attention?.pastDue.isEmpty ?? true)
      ? "/invoices?filter=unpaid" : "/invoices?filter=past_due"
  }

  @ViewBuilder
  private func familyContent(_ s: WidgetSnapshot, _ company: WidgetSnapshot.Company) -> some View {
    switch family {
    case .systemSmall: small(s, company)
    #if os(iOS)
      case .accessoryRectangular: rectangular(s, company)
    #endif
    case .systemMedium:
      if let brief = company.figures?.brief {
        briefMedium(s, company, brief)
      } else {
        content(s, company)
      }
    default: content(s, company)
    }
  }

  // MARK: - The money brief

  private func counted(_ n: Int, exact: Bool) -> String { exact ? "\(n)" : "\(n)+" }

  /// "To remind / 3 / $4,180 / Harbor Coffee / 18 days late", or the past-due
  /// invoices the same way.
  @ViewBuilder
  private func small(_ s: WidgetSnapshot, _ company: WidgetSnapshot.Company) -> some View {
    let figures = company.figures
    let brief = figures?.brief
    let first = figures?.attention?.pastDue.first
    let n = brief?.toRemind ?? figures?.outstanding?.pastDueCount ?? figures?.attention?.pastDue.count ?? 0
    VStack(alignment: .leading, spacing: 0) {
      if n == 0 {
        Image(systemName: "checkmark.circle.fill")
          .font(.title2).foregroundStyle(WidgetColor.good(scheme)).widgetAccentable()
          .accessibilityHidden(true)
        Text(quietText(s, brief))
          .font(.subheadline.weight(.semibold)).minimumScaleFactor(0.8).padding(.top, 6)
      } else {
        let row = brief?.rows.first
        let client = brief != nil ? row?.client ?? "" : first.map { $0.client.isEmpty ? $0.number : $0.client } ?? ""
        let lateSince = brief != nil ? row?.lateSince : first?.lateSince
        let amount = brief != nil ? brief?.amount : figures?.outstanding?.pastDueAmount
        Text(brief != nil ? s.string("widget_to_remind", "To remind") : s.string("past_due", "Past Due"))
          .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        Text(counted(n, exact: brief?.exact ?? figures?.outstanding?.pastDueExact ?? true))
          .font(.system(size: 32, weight: .bold, design: .rounded)).monospacedDigit()
          .lineLimit(1).minimumScaleFactor(0.5)
          .fixedSize(horizontal: false, vertical: true)
          .widgetAccentable()
        if let amount {
          Text(money(amount, compact: false))
            .font(.footnote.weight(.semibold)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.7)
            .privacySensitive()
            .accessibilityLabel(masked ? s.string("widget_amount_hidden", "Amount hidden") : amount.text)
        }
        Spacer(minLength: 4)
        if !client.isEmpty {
          Text(client).font(.footnote.weight(.medium)).lineLimit(1).privacySensitive()
        }
        if let late = WidgetText.daysLate(s, lateSince, now: entry.date) {
          Text(late).font(.caption2).lineLimit(1).foregroundStyle(WidgetColor.bad(scheme))
        }
      }
      if n == 0 || s.companies.count > 1 || stale(brief?.fetchedAt ?? figures?.fetchedAt) {
        Spacer(minLength: 0)
        WidgetFooter(
          snapshot: s, company: company, fetchedAt: brief?.fetchedAt ?? figures?.fetchedAt, now: entry.date)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .accessibilityElement(children: .combine)
  }

  private func stale(_ at: Date?) -> Bool {
    at.map { entry.date.timeIntervalSince($0) > kWidgetStaleAfter } ?? true
  }

  /// With no one to remind there may still be late invoices, reminded or only
  /// just late: "Nothing past due" is not said of them.
  private func quietText(_ s: WidgetSnapshot, _ brief: WidgetSnapshot.Brief?) -> String {
    brief != nil
      ? s.string("brief_no_one", "No one to remind today")
      : s.string("widget_nothing_past_due", "Nothing past due")
  }

  /// The header, two clients (a due-soon invoice where there are fewer), and
  /// when it was fetched.
  @ViewBuilder
  private func briefMedium(
    _ s: WidgetSnapshot, _ company: WidgetSnapshot.Company, _ brief: WidgetSnapshot.Brief
  ) -> some View {
    let clients = Array(brief.rows.prefix(2))
    let soon = Array((company.figures?.attention?.dueSoon ?? []).prefix(2 - clients.count))
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 4) {
        if brief.toRemind == 0 {
          Image(systemName: "checkmark.circle.fill").foregroundStyle(WidgetColor.good(scheme))
          Text(quietText(s, brief))
        } else {
          Text(s.string("needs_your_attention", "Needs attention"))
        }
      }
      .font(.subheadline.weight(.semibold))
      .lineLimit(1)
      .minimumScaleFactor(0.8)
      .widgetAccentable()
      ForEach(Array(clients.enumerated()), id: \.offset) { i, row in
        plainRow(
          s, name: row.client, status: WidgetText.daysLate(s, row.lateSince, now: entry.date),
          bad: i == 0, amount: row.amount)
      }
      ForEach(soon, id: \.id) { row in
        Link(destination: WidgetLink.url("/invoices/\(row.id)", company: company.id)) {
          plainRow(
            s, name: row.client.isEmpty ? row.number : row.client,
            status: WidgetText.dueIn(s, row.dueOn, now: entry.date), bad: false, amount: row.amount)
        }
      }
      Spacer(minLength: 0)
      WidgetFooter(
        snapshot: s, company: company, fetchedAt: brief.fetchedAt ?? company.figures?.fetchedAt,
        now: entry.date)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// "Harbor Coffee · 18 days late   $2,400": the name gives way first, the
  /// amount never.
  private func plainRow(
    _ s: WidgetSnapshot, name: String, status: String?, bad: Bool, amount: WidgetSnapshot.Money?
  ) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 4) {
      Text(name).fontWeight(.medium).privacySensitive()
      if let status {
        Text("·").foregroundStyle(.secondary)
        Text(status)
          .foregroundStyle(bad ? AnyShapeStyle(WidgetColor.bad(scheme)) : AnyShapeStyle(.secondary))
          .layoutPriority(1)
      }
      Spacer(minLength: 6)
      if let amount {
        Text(money(amount, compact: false))
          .fontWeight(.semibold).monospacedDigit()
          .layoutPriority(2)
          .privacySensitive()
          .accessibilityLabel(masked ? s.string("widget_amount_hidden", "Amount hidden") : amount.text)
      }
    }
    .font(.footnote)
    .lineLimit(1)
    .accessibilityElement(children: .combine)
  }

  #if os(iOS)
    /// "3 to remind / 2 due in 7 days / 1 quote expiring": counts only, a
    /// line only where there is something to count.
    private func rectangular(_ s: WidgetSnapshot, _ company: WidgetSnapshot.Company) -> some View {
      let lines = lockLines(s, company)
      return VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
          Text(line)
            .font(i == 0 ? .headline : .caption)
            .lineLimit(1).minimumScaleFactor(0.7)
            .widgetAccentable(i == 0)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
    }
  #endif

  /// The lock screen's lines, the first of them always there.
  func lockLines(_ s: WidgetSnapshot, _ company: WidgetSnapshot.Company) -> [String] {
    func line(_ key: String, _ fallback: String, _ n: Int, _ exact: Bool) -> String {
      WidgetText.fill(s.string(key, fallback), ["count": counted(n, exact: exact)])
    }
    guard let b = company.figures?.brief else {
      guard let o = company.figures?.outstanding, let n = o.pastDueCount, n > 0 else {
        return [quietText(s, nil)]
      }
      return [line("past_due_count_label", ":count past due", n, o.pastDueExact)]
    }
    var out = [
      b.toRemind == 0
        ? quietText(s, b) : line("widget_to_remind_count", ":count to remind", b.toRemind, b.exact)
    ]
    if let n = b.dueSoon, n > 0 {
      out.append(line("widget_due_week_count", ":count due in 7 days", n, b.dueSoonExact))
    }
    if let n = b.quotes, n > 0 {
      out.append(
        n == 1 && b.quotesExact
          ? s.string("widget_quotes_expiring_one", "1 quote expiring")
          : line("widget_quotes_expiring_many", ":count quotes expiring", n, b.quotesExact))
    }
    return out
  }

  // MARK: - The invoices

  private var masked: Bool { entry.config.hideAmounts.masks(appLock: entry.snapshot?.appLock ?? false) }

  private func money(_ m: WidgetSnapshot.Money?, compact: Bool) -> String {
    guard let m else { return "—" }
    return masked ? kWidgetMask : (compact ? m.compact : m.text)
  }

  @ViewBuilder
  private func content(_ s: WidgetSnapshot, _ company: WidgetSnapshot.Company) -> some View {
    let attention = company.figures?.attention
    let late = attention?.pastDue ?? []
    let soon = attention?.dueSoon ?? []
    let large = family == .systemLarge
    // Measured: a medium widget's content area (~126 pt) holds the header,
    // two rows and the footer; three spilled past its edges. A large holds
    // six, or five and the "Due soon" heading that keeps a due-soon row from
    // sitting under "Past due".
    let split = large && !late.isEmpty && !soon.isEmpty
    let capacity = large ? (split ? 5 : 6) : 2
    let lateRows = Array(late.prefix(capacity))
    let soonRows = Array(soon.prefix(capacity - lateRows.count))
    VStack(alignment: .leading, spacing: 4) {
      header(s, company, late: late)
      if lateRows.isEmpty && soonRows.isEmpty {
        if let next = attention?.nextDue {
          // Nothing to chase: what falls due next, drawn as a row — with its
          // amount — not a run-on sentence.
          sectionLabel(s.string("next_due", "Next due"))
          invoiceRow(s, company, next)
        }
      } else {
        ForEach(lateRows, id: \.id) { row in invoiceRow(s, company, row) }
        if split && !soonRows.isEmpty { sectionLabel(s.string("widget_due_soon", "Due soon")) }
        ForEach(soonRows, id: \.id) { row in invoiceRow(s, company, row) }
      }
      // A large with room to spare is not a stretched medium: the spare
      // space carries the total the rows add up to — under the rows, so the
      // gap falls at the bottom rather than splitting the widget.
      if large && lateRows.count + soonRows.count <= 3 {
        outstandingBlock(s, company).padding(.top, 6)
      }
      Spacer(minLength: 0)
      WidgetFooter(snapshot: s, company: company, fetchedAt: company.figures?.fetchedAt, now: entry.date)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  /// "⚠ Past due · 2 · $3.1K", or a green "✓ Nothing past due" — the good
  /// state says so, rather than looking like an error.
  @ViewBuilder
  private func header(_ s: WidgetSnapshot, _ company: WidgetSnapshot.Company, late: [WidgetSnapshot.InvoiceRow])
    -> some View
  {
    HStack(spacing: 4) {
      if late.isEmpty {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(WidgetColor.good(scheme))
        Text(s.string("widget_nothing_past_due", "Nothing past due"))
      } else {
        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(WidgetColor.bad(scheme))
        Text("\(s.string("past_due", "Past Due")) · \(pastDueCount(company, fallback: late.count))")
        if let a = company.figures?.outstanding?.pastDueAmount {
          // Two children, so right-to-left keeps the dot between the pieces.
          Text("·").foregroundStyle(.secondary)
          Text(money(a, compact: true)).foregroundStyle(.secondary).privacySensitive()
        }
      }
    }
    .font(.subheadline.weight(.semibold))
    .lineLimit(1)
    .minimumScaleFactor(0.8)
    .widgetAccentable()
    .accessibilityElement(children: .combine)
  }

  private func sectionLabel(_ text: String) -> some View {
    Text(text)
      .font(.caption.weight(.semibold))
      .foregroundStyle(.secondary)
      .padding(.top, 2)
  }

  /// The real past-due count ("12", or "50+"), not the rows shown.
  private func pastDueCount(_ company: WidgetSnapshot.Company, fallback: Int) -> String {
    guard let o = company.figures?.outstanding, let n = o.pastDueCount else { return "\(fallback)" }
    return o.pastDueExact ? "\(n)" : "\(n)+"
  }

  @ViewBuilder
  private func outstandingBlock(_ s: WidgetSnapshot, _ company: WidgetSnapshot.Company) -> some View {
    if let o = company.figures?.outstanding {
      Link(destination: WidgetLink.url("/invoices?filter=unpaid", company: company.id)) {
        VStack(alignment: .leading, spacing: 1) {
          Divider().padding(.bottom, 6)
          Text(s.string("outstanding", "Outstanding")).font(.caption).foregroundStyle(.secondary)
          Text(masked ? kWidgetHeroMask : o.amount.text)
            .font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.5)
            .privacySensitive()
            .widgetAccentable()
            .accessibilityLabel(masked ? s.string("widget_amount_hidden", "Amount hidden") : o.amount.text)
          if let share = o.pastDueShare {
            PastDueBar(share: share).padding(.vertical, 4)
          }
          Text(WidgetText.fill(s.string("unpaid_count_label", ":count unpaid"), ["count": "\(o.unpaidCount)"]))
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.bottom, 4)
      }
      .accessibilityElement(children: .combine)
    }
  }

  /// Who owes it and how much on the first line; which invoice and how late
  /// on the second. The full amount: a per-invoice `$1.2K` hid the cents a
  /// user chasing it wants.
  @ViewBuilder
  private func invoiceRow(_ s: WidgetSnapshot, _ company: WidgetSnapshot.Company, _ row: WidgetSnapshot.InvoiceRow)
    -> some View
  {
    let lateText = WidgetText.daysLate(s, row.lateSince, now: entry.date)
    let status = lateText ?? WidgetText.dueIn(s, row.dueOn, now: entry.date) ?? ""
    HStack(spacing: 0) {
      Link(destination: WidgetLink.url("/invoices/\(row.id)", company: company.id)) {
        VStack(alignment: .leading, spacing: 0) {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(row.client.isEmpty ? row.number : row.client)
              .font(.footnote.weight(.medium)).lineLimit(1)
              .privacySensitive()
            Spacer(minLength: 6)
            Text(money(row.amount, compact: false))
              .font(.footnote.weight(.semibold)).monospacedDigit()
              .lineLimit(1).minimumScaleFactor(0.7)
              // Shrunk only by a long amount's width, never by the medium's
              // height: there it came out a size smaller than the client.
              .fixedSize(horizontal: false, vertical: true)
              .privacySensitive()
              .accessibilityLabel(masked ? s.string("widget_amount_hidden", "Amount hidden") : row.amount.text)
          }
          HStack(spacing: 3) {
            if lateText != nil { Image(systemName: "exclamationmark.circle.fill") }
            Text(
              [row.client.isEmpty ? "" : row.number, status].filter { !$0.isEmpty }.joined(separator: " · "))
          }
          .font(.caption2)
          .lineLimit(1)
          .foregroundStyle(lateText != nil ? AnyShapeStyle(WidgetColor.bad(scheme)) : AnyShapeStyle(.secondary))
        }
        .padding(.leading, 8).padding(.trailing, lateText != nil ? 4 : 8).padding(.vertical, 4)
      }
      .accessibilityElement(children: .combine)
      // Remind: a past-due invoice's email screen, one tap from the row that
      // says how late it is. A link only — sending stays in the app.
      if lateText != nil {
        Link(destination: WidgetLink.url("/invoices/\(row.id)/email", company: company.id)) {
          Image(systemName: "envelope")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.tint)
            .frame(width: 34, height: 28)
            .contentShape(Rectangle())
            .widgetAccentable()
        }
        .accessibilityLabel(
          "\(s.string("email_invoice", "Email Invoice")) \(row.number)")
      }
    }
    .background(.quaternary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
  }
}
