import SwiftUI

struct ReflectView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.scenePhase) private var scenePhase
  @State private var isOnScreen = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if model.spendingBreakdown == nil, model.reportsPhase != .loaded {
          PhasePlaceholder(phase: model.reportsPhase) {
            await model.refreshReportsIfNeeded(force: true)
          }
        } else {
          // Reports from the cache or an earlier load stay up when a refresh
          // fails; say so, as Rewards does, rather than pass them off as fresh.
          if let message = model.reportsStaleMessage {
            Label(message, systemImage: "wifi.exclamationmark")
              .font(.footnote)
              .foregroundStyle(Theme.rowSecondary)
          }
          // Full width above the grid so it leads on iPad too.
          monthCard

          // Two columns on a regular-width iPad, in a Grid so each row's
          // cards share the taller one's height instead of floating at
          // their own sizes.
          if horizontalSizeClass == .regular {
            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
              GridRow {
                incomeCard
                netWorthCard
              }
              GridRow {
                ageCard
                  .gridCellColumns(2)
              }
            }
          } else {
            VStack(spacing: 12) {
              incomeCard
              netWorthCard
              ageCard
            }
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 24)
      .animation(Theme.Motion.arrive, value: model.reportsPhase)
    }
    .background(Theme.canvas)
    .navigationTitle("Insights")
    .navigationBarTitleDisplayMode(.large)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        DestinationsMenu()
      }
    }
    // Reports are not fetched on launch (#180). This runs when Reflect
    // appears and whenever a local write marks them stale; the model skips the
    // fetch when neither the plan cursor nor this device's writes have moved,
    // unless the reports are from an earlier day or a few minutes old.
    .task(id: model.reportsRefreshGeneration) {
      await model.refreshReportsIfNeeded()
    }
    .refreshable {
      await model.refresh(slices: TabRefresh.reflect, quiet: false, force: true)
    }
    // Keep the daily summary current: the policy treats reports from an
    // earlier day, or more than a few minutes old, as stale, so check again
    // when the app comes back to Reflect and when the day turns.
    .onAppear { isOnScreen = true }
    .onDisappear { isOnScreen = false }
    .onChange(of: scenePhase) { _, phase in
      guard phase == .active, isOnScreen else { return }
      Task { await model.refreshReportsIfNeeded() }
    }
    // Earned is asked for by category id: reports requested before the
    // categories loaded are refetched once the Inflow category is known.
    .onChange(of: ReflectMaths.earnedCategoryIDs(model.categoryGroups)) {
      guard isOnScreen else { return }
      Task { await model.refreshReportsIfNeeded() }
    }
    .task {
      for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged) {
        await model.refreshReportsIfNeeded()
      }
    }
  }

  /// Month to date and the spending breakdown in one card: both are this
  /// month's spending and open the same detail screen, so the total shows once.
  /// Both are net of refunds, so an amount here can be negative.
  private var monthCard: some View {
    ReflectCard(icon: "calendar", title: "Month to Date") {
      SpendingBreakdownDetailView()
    } content: {
      monthContent
    }
  }

  private var incomeCard: some View {
    ReflectCard(icon: "arrow.left.arrow.right", title: "Income vs Spending") {
      IncomeVsSpendingDetailView()
    } content: {
      incomeContent
    }
  }

  private var netWorthCard: some View {
    ReflectCard(icon: "building.columns.fill", title: "Net Worth") {
      NetWorthDetailView()
    } content: {
      netWorthContent
    }
  }

  private var ageCard: some View {
    ReflectCard(icon: "clock.fill", title: "Money Age") {
      AgeOfMoneyDetailView()
    } content: {
      ageContent
    }
  }

  private var monthToDate: MonthToDate? {
    model.dailySpending.flatMap { MonthToDate($0, includeQuiet: model.includeQuietSpending, now: .now) }
  }

  @ViewBuilder
  private var monthContent: some View {
    if let report = model.spendingBreakdown {
      let split = ReflectMaths.split(report.groups)
      let rows = model.includeQuietSpending
        ? (split.primary + split.quiet).sorted { $0.amount > $1.amount }
        : split.primary
      if let pace = monthToDate {
        let stacked = VStack(alignment: .leading, spacing: 16) {
          MonthToDateSummary(pace: pace, currencyFormat: model.currencyFormat)
          Divider()
          categories(rows)
        }
        if horizontalSizeClass == .regular, !dynamicTypeSize.isAccessibilitySize {
          // Side by side only when the card itself is wide enough: a regular
          // window can still be narrow beside the iPad sidebar.
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 24) {
              MonthToDateSummary(pace: pace, currencyFormat: model.currencyFormat)
                .frame(minWidth: 300)
              Divider()
              categories(rows)
                .frame(minWidth: 300)
            }
            // Size to the taller column so the divider runs its full height.
            .fixedSize(horizontal: false, vertical: true)
            stacked
          }
        } else {
          stacked
        }
      } else {
        // No daily figures for this month: the app stayed open past month
        // end, say. Show the breakdown with its own total, labelled with the
        // month it was fetched for rather than the new one.
        let total = rows.map(\.amount).saturatingSum()
        VStack(alignment: .leading, spacing: 12) {
          Text(model.dailySpending.flatMap { Date(isoDateString: $0.monthStart)?.monthYearLabel } ?? Date.now.monthYearLabel)
            .font(.subheadline)
            .foregroundStyle(.secondary)
          Text(MoneyCodec.displayString(for: total, currencyFormat: model.currencyFormat))
            .font(.title.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(Theme.textPrimary)
            .rollingNumber(total)
          categories(rows)
        }
      }
    }
  }

  @ViewBuilder
  private func categories(_ rows: [SpendingBreakdownGroup]) -> some View {
    if !rows.isEmpty {
      VStack(alignment: .leading, spacing: 12) {
        StackedShareBar(segments: ReflectMaths.shareSegments(rows, limit: 5))

        // Accessibility sizes put the amount under the name so neither is cut.
        let stacks = dynamicTypeSize.isAccessibilitySize
        let layout = stacks
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
          : AnyLayout(HStackLayout(spacing: 8))

        layout {
          Text("Top Categories")
          if !stacks {
            Spacer()
          }
          Text("Spent")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 8) {
          ForEach(rows.prefix(5).enumerated(), id: \.element.id) { index, group in
            MoneyRow { stacks in
              HStack(spacing: 8) {
                Circle()
                  .fill(Theme.chartColour(index))
                  .frame(width: 8, height: 8)
                Text(group.categoryName)
                  .font(.subheadline)
                  .foregroundStyle(Theme.textPrimary)
                  .lineLimit(stacks ? nil : 1)
              }
            } figure: { stacks in
              Text(MoneyCodec.displayString(for: group.amount, currencyFormat: model.currencyFormat))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
                .moneyFigure(stacks)
                // Under the name, past the colour dot.
                .padding(.leading, stacks ? 16 : 0)
            }
          }
          if rows.count > 5 {
            let remainder = rows.dropFirst(5).map(\.amount).saturatingSum()
            MoneyRow { stacks in
              HStack(spacing: 8) {
                Circle()
                  .fill(Color.secondary.opacity(0.4))
                  .frame(width: 8, height: 8)
                Text("All Others")
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
              }
            } figure: { stacks in
              Text(MoneyCodec.displayString(for: remainder, currencyFormat: model.currencyFormat))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .moneyFigure(stacks)
                // Under the name, past the colour dot.
                .padding(.leading, stacks ? 16 : 0)
            }
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    } else {
      Text("No spending recorded this month.")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  @ViewBuilder
  private var netWorthContent: some View {
    if let report = model.netWorth, let latest = report.periods.last, latest.accounts.isEmpty {
      Text("No accounts yet.")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    } else if let report = model.netWorth, let latest = report.periods.last {
      let groups = NetWorthMaths.groups(latest.accounts)
      let assets = groups.first { $0.kind == .assets }?.total ?? 0
      let debts = groups.first { $0.kind == .debts }?.total ?? 0
      let previous = report.periods.dropLast().last
      let change = previous.flatMap { NetWorthMaths.change(from: $0.netWorth, to: latest.netWorth) }
      VStack(alignment: .leading, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(MoneyCodec.displayString(for: latest.netWorth, currencyFormat: model.currencyFormat))
            .font(.title.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(Theme.textPrimary)
            .rollingNumber(latest.netWorth)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
          if let previous, let change {
            Text("\(MoneyCodec.signedDisplayString(for: change, currencyFormat: model.currencyFormat)) since \(LedgerDate.shortDateString(fromISO: previous.endDate))")
              .font(.caption)
              .monospacedDigit()
              .foregroundStyle(Theme.signedReportColour(change))
              .rollingNumber(change)
          }
        }

        // Accessibility sizes put each figure under its label, and a figure
        // that is still too wide shrinks instead of breaking inside the number.
        MoneyRow(stackedSpacing: 2) { _ in
          Text("Assets")
            .foregroundStyle(Theme.accent)
        } figure: { stacks in
          Text(MoneyCodec.displayString(for: assets, currencyFormat: model.currencyFormat))
            .monospacedDigit()
            .foregroundStyle(Theme.textPrimary)
            .moneyFigure(stacks)
        }
        .font(.subheadline)
        MoneyRow(stackedSpacing: 2) { _ in
          Text("Debts")
            .foregroundStyle(Theme.outflow)
        } figure: { stacks in
          Text(MoneyCodec.displayString(for: debts, currencyFormat: model.currencyFormat))
            .monospacedDigit()
            .foregroundStyle(Theme.textPrimary)
            .moneyFigure(stacks)
        }
        .font(.subheadline)

        if report.periods.count > 1 {
          TrendChart(
            values: report.periods.map { Double($0.netWorth) },
            labels: LedgerDate.periodAxisLabels(report.periods.map(\.period)),
            voice: .money("Net worth", periods: report.periods.map(\.period), currencyFormat: model.currencyFormat),
            axisLabel: { NetWorthMaths.axisLabel($0, step: $1, currencyFormat: model.currencyFormat) },
            minimumSpan: 1000
          )
        }
      }
    }
  }

  @ViewBuilder
  private var incomeContent: some View {
    if let report = model.incomeVsSpending {
      let now = Date.now
      let monthKey = IncomeVsSpendingMaths.currentMonthKey(from: now)
      let month = report.periods.first { $0.period == monthKey }
      let monthActive = IncomeVsSpendingMaths.hasActivity(periods: report.periods, matching: monthKey)
      VStack(alignment: .leading, spacing: 12) {
        monthNetHeadline(
          monthName: IncomeVsSpendingMaths.monthName(from: now),
          month: month,
          hasActivity: monthActive
        )

        // Zero-filled over the twelve months the model asked for, so a month
        // with no lines keeps its place on the axis.
        let monthStart = now.startOfMonth()
        let windowStart = LedgerDate.gregorian.date(byAdding: .month, value: -11, to: monthStart) ?? monthStart
        let rows = IncomeVsSpendingMaths.zeroFill(
          periods: report.periods,
          interval: .month,
          from: windowStart.isoDateString,
          to: now.isoDateString
        )
        if !rows.isEmpty {
          PairedColumnChart(
            pairs: rows.map { (Double($0.income), Double(abs($0.spending))) },
            labels: LedgerDate.periodAxisLabels(rows.map(\.period)),
            voice: .money(
              "Income and spending",
              periods: rows.map(\.period),
              currencyFormat: model.currencyFormat
            ),
            height: 90
          )
        }

        let legendLayout = dynamicTypeSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
          : AnyLayout(HStackLayout(spacing: 16))
        legendLayout {
          legendDot(colour: Theme.inflow, label: "Income")
          legendDot(colour: Theme.outflow, label: "Spending")
        }
      }
    }
  }

  /// This month's net. Its income and spending are in the columns below.
  private func monthNetHeadline(monthName: String, month: IncomeVsSpendingPeriod?, hasActivity: Bool) -> some View {
    let net = month?.net ?? 0
    return VStack(alignment: .leading, spacing: 2) {
      Text("Net in \(monthName)")
        .font(.caption)
        .foregroundStyle(.secondary)
      Text(MoneyCodec.signedDisplayString(for: net, currencyFormat: model.currencyFormat))
        .font(.title.weight(.medium))
        .monospacedDigit()
        .foregroundStyle(Theme.signedReportColour(net))
        .rollingNumber(net)
      if !hasActivity {
        Text("No activity yet")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private var ageContent: some View {
    if let report = model.ageOfMoney {
      let measured = report.periods.filter { $0.ageOfMoneyDays != nil }
      let ages = measured.compactMap(\.ageOfMoneyDays)
      VStack(alignment: .leading, spacing: 12) {
        if let latest = ages.last {
          Text(ReflectMaths.daysLabel(Int(latest.rounded()), capitalised: true))
            .font(.title.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(Theme.textPrimary)
            .rollingNumber(Int(latest.rounded()))
        } else {
          Text("Not enough data yet")
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        if ages.count > 1 {
          Sparkline(
            values: ages,
            voice: .days("Money age", periods: measured.map(\.period)),
            colour: Theme.inflow
          )
        }
      }
    }
  }

  private func legendDot(colour: Color, label: String) -> some View {
    HStack(spacing: 5) {
      Circle()
        .fill(colour)
        .frame(width: 8, height: 8)
      Text(label)
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }
}

struct ReflectCard<Destination: View, Content: View>: View {
  let icon: String
  let title: String
  @ViewBuilder let destination: () -> Destination
  @ViewBuilder let content: () -> Content
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    NavigationLink {
      destination()
    } label: {
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          let titleText = Text(title)
            .font(.subheadline.weight(.semibold))
          let iconImage = Image(systemName: icon)
            .font(.subheadline)
          if dynamicTypeSize.isAccessibilitySize {
            // Under the icon, so a long word such as "Spending" has the card's width.
            VStack(alignment: .leading, spacing: 4) {
              iconImage
                .accessibilityHidden(true)
              titleText
            }
          } else {
            Label {
              titleText
            } icon: {
              iconImage
            }
          }
          Spacer()
          Image(systemName: "chevron.forward")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
        }
        .foregroundStyle(Theme.accent)

        content()
      }
      .padding(16)
      // Fill the row's height in the iPad grid, content pinned to the top.
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .cardSurface()
      .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }
    .buttonStyle(.pressable)
  }
}

/// Orders a Reflect detail screen's report fetches so only the latest may
/// commit. `.task(id:)` cancels a fetch superseded by a filter change, but
/// Retry runs in its own `Task` that nothing cancels, so cancellation alone
/// cannot tell an obsolete request from the current one. A generation rather
/// than a filter key also rejects the first of two requests for the same
/// filter (A → B → A). A superseded or cancelled fetch must not overwrite or
/// clear the current report, nor flash an error, so `mayCommit` is the one
/// check a fetch makes before touching the screen.
struct ReportFetchGate {
  private(set) var generation = 0

  mutating func begin() -> Int {
    generation += 1
    return generation
  }

  func isCurrent(_ token: Int) -> Bool {
    token == generation
  }

  /// True only while `token` is the latest request and the calling task has
  /// not been cancelled.
  func mayCommit(_ token: Int) -> Bool {
    isCurrent(token) && !Task.isCancelled
  }
}

struct SpendingGroupSection: Identifiable {
  let id: String
  let name: String
  var amount: Int
  var rows: [SpendingBreakdownGroup]
}

extension ChartVoice {
  /// A chart of amounts in milliunits, one per report period key.
  static func money(_ name: String, periods: [String], currencyFormat: CurrencyFormat?) -> ChartVoice {
    money(name, periodNames: periods.map(LedgerDate.spokenPeriodLabel), currencyFormat: currencyFormat)
  }

  /// The same, with the spoken period names already chosen.
  static func money(_ name: String, periodNames: [String], currencyFormat: CurrencyFormat?) -> ChartVoice {
    ChartVoice(name: name, unit: "Amount", periodNames: periodNames) {
      MoneyCodec.displayString(for: NetWorthMaths.milliunits($0), currencyFormat: currencyFormat)
    }
  }

  /// A chart of money age in days, one per report period key.
  static func days(_ name: String, periods: [String]) -> ChartVoice {
    ChartVoice(name: name, unit: "Days", periodNames: periods.map(LedgerDate.spokenPeriodLabel)) {
      ReflectMaths.daysLabel(Int($0.rounded()))
    }
  }
}

enum ReflectMaths {
  /// "1 day" / "12 days", or "1 Day" / "12 Days" for headlines.
  static func daysLabel(_ days: Int, capitalised: Bool = false) -> String {
    let singular = abs(days) == 1
    let unit = capitalised ? (singular ? "Day" : "Days") : (singular ? "day" : "days")
    return "\(days) \(unit)"
  }

  /// Shared empty state for a report window with nothing to show.
  @MainActor
  static func emptyRange(title: String, systemImage: String) -> some View {
    ContentUnavailableView(
      title,
      systemImage: systemImage,
      description: Text("Adjust the dates or clear filters to show more transactions.")
    )
  }

  /// The report filter for income with no category: the uncategorised
  /// pseudo-category, plus "Inflow: Ready to Assign", the bookkeeping
  /// category a YNAB import files income under. The rewards engine draws the
  /// same line between income and a refund (`isSpendRefund`).
  static func earnedCategoryIDs(_ groups: [CategoryGroup]) -> [String] {
    [CategoryGroup.uncategorisedCategoryID] + groups.flatMap(\.categories)
      .filter { $0.name.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("inflow:") }
      .map(\.id)
  }

  static func split(_ groups: [SpendingBreakdownGroup]) -> (primary: [SpendingBreakdownGroup], quiet: [SpendingBreakdownGroup]) {
    let primary = groups.filter { !CategoryGroup.isQuietName($0.categoryGroupName) }
    let quiet = groups.filter { CategoryGroup.isQuietName($0.categoryGroupName) }
    return (primary, quiet)
  }

  static func groupSections(_ rows: [SpendingBreakdownGroup]) -> [SpendingGroupSection] {
    var order: [String] = []
    var byGroup: [String: SpendingGroupSection] = [:]
    for row in rows {
      if byGroup[row.categoryGroupID] == nil {
        order.append(row.categoryGroupID)
        byGroup[row.categoryGroupID] = SpendingGroupSection(
          id: row.categoryGroupID, name: row.categoryGroupName, amount: 0, rows: []
        )
      }
      // Net of refunds: a category refunded more than it spent reduces the group.
      byGroup[row.categoryGroupID]?.amount += row.amount
      byGroup[row.categoryGroupID]?.rows.append(row)
    }
    return order.compactMap { byGroup[$0] }.sorted { $0.amount > $1.amount }
  }

  /// Shares of the money spent. A category refunded more than it spent has a
  /// negative amount and no segment.
  static func shareSegments(_ groups: [SpendingBreakdownGroup], limit: Int) -> [(colour: Color, fraction: Double)] {
    let spent = { (group: SpendingBreakdownGroup) in Double(max(group.amount, 0)) }
    let total = groups.reduce(0.0) { $0 + spent($1) }
    guard total > 0 else {
      return []
    }
    var segments: [(colour: Color, fraction: Double)] = groups.prefix(limit).enumerated().compactMap { index, group in
      group.amount > 0 ? (colour: Theme.chartColour(index), fraction: spent(group) / total) : nil
    }
    let remainder = groups.dropFirst(limit).reduce(0.0) { $0 + spent($1) }
    if remainder > 0 {
      segments.append((colour: Color.secondary.opacity(0.4), fraction: remainder / total))
    }
    return segments
  }
}

/// Month-to-date spending, worked out from `DailySpending` with the same
/// quiet-group rule as the spending breakdown so the two totals agree.
struct MonthToDate: Equatable {
  /// Today's day of the month, from 1.
  let day: Int
  let daysInMonth: Int
  /// Spending on each day from the 1st to today, in milliunits, net of
  /// refunds: a day refunded more than it spent is negative.
  let daily: [Int]
  /// The month's income with no category, so a refund, which is filed under
  /// what it refunds, is left out. `nil` when the reports in hand were
  /// fetched without it. `includeQuiet` hides spending and leaves this alone.
  let earned: Int?

  init?(_ spending: DailySpending, includeQuiet: Bool, now: Date, calendar: Calendar = LedgerDate.gregorian) {
    // The app can stay open into a new month without a refetch; last
    // month's days would read as nothing spent, so the card drops the
    // summary and shows only the fetched month's breakdown until then.
    guard spending.monthStart == now.startOfMonth(calendar: calendar).isoDateString,
          let days = calendar.range(of: .day, in: .month, for: now)?.count
    else { return nil }
    let all = Self.byDate(spending.all)
    let quiet = includeQuiet ? [:] : spending.quiet.map(Self.byDate) ?? [:]
    // Walk the same dates the overview requested, from this calendar's month
    // start, and key them as the server does (ISO dates). The month is the
    // Gregorian one the overview fetched, whatever calendar the device uses.
    var amounts: [Int] = []
    var date = now.startOfMonth(calendar: calendar)
    while date <= now, amounts.count < days {
      let key = date.isoDateString
      amounts.append((all[key] ?? 0) - (quiet[key] ?? 0))
      guard let next = calendar.date(byAdding: .day, value: 1, to: date) else { break }
      date = next
    }
    guard !amounts.isEmpty else { return nil }
    day = amounts.count
    daysInMonth = days
    daily = amounts
    earned = spending.earned.map { $0.periods.map(\.income).saturatingSum() }
  }

  private static func byDate(_ report: IncomeVsSpendingReport) -> [String: Int] {
    Dictionary(report.periods.map { ($0.period, $0.spending) }, uniquingKeysWith: +)
  }

  var today: Int { daily.last ?? 0 }
  var total: Int { daily.saturatingSum() }

  /// Running total at the end of each day so far.
  var cumulative: [Int] {
    daily.reduce(into: [Int]()) { totals, amount in totals.append((totals.last ?? 0) + amount) }
  }

  var average: Int { Self.rounded(Double(total) / Double(day)) }

  /// The average as it stood at the end of yesterday; `nil` on the 1st.
  var yesterdayAverage: Int? {
    guard day > 1 else { return nil }
    return Self.rounded(Double(total - today) / Double(day - 1))
  }

  /// The month's total if every remaining day matches the average so far.
  var projection: Int { Self.rounded(Double(total) / Double(day) * Double(daysInMonth)) }

  /// Milliunits round to whole cents, as the server stores them.
  private static func rounded(_ milliunits: Double) -> Int {
    Int((milliunits / 10).rounded()) * 10
  }
}

/// The month-to-date card's body, in the shape of a daily summary: day of
/// the month, today, the month so far, the daily average then and yesterday,
/// and where the month ends at that pace.
struct MonthToDateSummary: View {
  let pace: MonthToDate
  let currencyFormat: CurrencyFormat?
  var now: Date = .now

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  private func money(_ milliunits: Int) -> String {
    MoneyCodec.displayString(for: milliunits, currencyFormat: currencyFormat)
  }

  private var monthName: String { IncomeVsSpendingMaths.monthName(from: now) }

  /// Values move under their labels from xxLarge text, where a label and
  /// its value no longer fit side by side on a phone.
  private var stacksValues: Bool { dynamicTypeSize >= .xxLarge }

  /// Keeps the icon column even as text grows.
  @ScaledMetric(relativeTo: .subheadline) private var iconWidth: CGFloat = 24

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      line("calendar.day.timeline.leading", "Day \(pace.day) of \(pace.daysInMonth)", nil)
      if let earned = pace.earned {
        line("arrow.down.circle", "Earned this month", money(earned))
      }
      line("sun.max", "Spent today", money(pace.today))
      line("banknote", "Spent this month", money(pace.total), rolling: pace.total)
      line("chart.bar", "Daily average", "\(money(pace.average))/day")
      if let yesterday = pace.yesterdayAverage {
        line(trendSymbol(yesterday), "Yesterday's average", "\(money(yesterday))/day")
      }
      line("target", "Month projection", money(pace.projection))

      // The month so far as a running total, dashed on to the projection.
      MonthToDateChart(pace: pace)
        .frame(height: stacksValues ? 72 : 60)
        .padding(.top, 4)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(accessibilitySummary)
  }

  /// Which way the average moved since yesterday.
  private func trendSymbol(_ yesterday: Int) -> String {
    if pace.average > yesterday { return "chart.line.uptrend.xyaxis" }
    if pace.average < yesterday { return "chart.line.downtrend.xyaxis" }
    return "chart.line.flattrend.xyaxis"
  }

  /// One summary line; `rolling` marks the month total, which is emphasised
  /// and rolls when it changes.
  @ViewBuilder
  private func line(_ symbol: String, _ label: String, _ value: String?, rolling: Int? = nil) -> some View {
    let stacksIcon = dynamicTypeSize.isAccessibilitySize
    let labelLayout = stacksIcon
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    let labelText = labelLayout {
      Image(systemName: symbol)
        // One icon size down the column, even beside the larger total.
        .font(.subheadline)
        .foregroundStyle(Theme.accent)
        .frame(width: iconWidth)
        .accessibilityHidden(true)
      Text(label)
        .foregroundStyle(value == nil ? Theme.textPrimary : .secondary)
        // One line where the value sits beside it; free to wrap once
        // large text stacks the value underneath.
        .lineLimit(stacksValues ? nil : 1)
        .minimumScaleFactor(0.8)
        .fixedSize(horizontal: false, vertical: stacksValues)
    }
    let valueText = value.map {
      Text($0)
        .fontWeight(rolling == nil ? .regular : .semibold)
        .monospacedDigit()
        .foregroundStyle(Theme.textPrimary)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }
    let valueView = Group {
      if let rolling {
        valueText.rollingNumber(rolling)
      } else {
        valueText
      }
    }
    Group {
      if stacksValues {
        VStack(alignment: .leading, spacing: 2) {
          labelText
          // Under the label text, not the icon.
          valueView
            .padding(.leading, stacksIcon ? 0 : iconWidth + 8)
        }
      } else {
        HStack(alignment: .firstTextBaseline) {
          labelText
          Spacer(minLength: 8)
          valueView
        }
      }
    }
    .font(rolling == nil ? .subheadline : .body)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var accessibilitySummary: String {
    var parts = ["Day \(pace.day) of \(pace.daysInMonth)"]
    if let earned = pace.earned {
      parts.append("Earned \(money(earned)) in \(monthName)")
    }
    parts += [
      "Spent \(money(pace.today)) today, \(money(pace.total)) in \(monthName)",
      "Averaging \(money(pace.average)) a day",
    ]
    if let yesterday = pace.yesterdayAverage {
      let direction = pace.average > yesterday ? "Up from" : pace.average < yesterday ? "Down from" : "The same as"
      parts.append("\(direction) \(money(yesterday)) a day yesterday")
    }
    parts.append("Month projection \(money(pace.projection))")
    return parts.joined(separator: ". ")
  }
}

/// Cumulative spend to today, then a dashed line to month end at the
/// current daily average. Three x ticks (the 1st, today, month end) carry
/// the scale; the summary lines above give the amounts.
private struct MonthToDateChart: View {
  let pace: MonthToDate

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var progress: CGFloat = 0

  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      let labelHeight: CGFloat = 16
      let plot = CGRect(x: 0, y: 4, width: size.width, height: max(size.height - labelHeight - 4, 1))
      let totals = pace.cumulative
      // A refund can leave an earlier day's running total above today's.
      let top = Double(max(pace.projection, totals.max() ?? 0, 1))
      // Day d sits at the end of its own column: day 0 is the month's start.
      let point = { (day: Int, amount: Int) -> CGPoint in
        CGPoint(
          x: plot.minX + plot.width * CGFloat(day) / CGFloat(pace.daysInMonth),
          y: plot.maxY - plot.height * CGFloat(Double(max(amount, 0)) / top)
        )
      }
      let actual = [point(0, 0)] + totals.enumerated().map { point($0.offset + 1, $0.element) }
      let todayPoint = actual.last ?? point(0, 0)
      let endPoint = point(pace.daysInMonth, pace.projection)

      ZStack(alignment: .topLeading) {
        // Baseline.
        Path { path in
          path.move(to: CGPoint(x: plot.minX, y: plot.maxY))
          path.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
        }
        .stroke(Theme.surfaceMuted, lineWidth: 1)

        // Today's hairline.
        Path { path in
          path.move(to: CGPoint(x: todayPoint.x, y: plot.minY))
          path.addLine(to: CGPoint(x: todayPoint.x, y: plot.maxY))
        }
        .stroke(Color.secondary.opacity(0.25), lineWidth: 1)

        Group {
          Path { path in
            path.move(to: CGPoint(x: plot.minX, y: plot.maxY))
            for p in actual { path.addLine(to: p) }
            path.addLine(to: CGPoint(x: todayPoint.x, y: plot.maxY))
            path.closeSubpath()
          }
          .fill(
            LinearGradient(
              colors: [Theme.accent.opacity(0.28), Theme.accent.opacity(0.04)],
              startPoint: .top,
              endPoint: .bottom
            )
          )

          Path { path in
            path.move(to: actual[0])
            for p in actual.dropFirst() { path.addLine(to: p) }
          }
          .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .mask(alignment: .leading) {
          Rectangle().frame(width: max(size.width * progress, 0.1))
        }

        if pace.day < pace.daysInMonth {
          Path { path in
            path.move(to: todayPoint)
            path.addLine(to: endPoint)
          }
          .stroke(Color.secondary.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 4]))
          .opacity(Double(progress))

          Circle()
            .strokeBorder(Color.secondary.opacity(0.7), lineWidth: 1.5)
            .background(Circle().fill(Theme.card))
            .frame(width: 7, height: 7)
            .position(endPoint)
            .opacity(Double(progress))
        }

        Circle()
          .fill(Theme.accent)
          .overlay(Circle().stroke(Theme.card, lineWidth: 2))
          .frame(width: 9, height: 9)
          .position(todayPoint)
          .opacity(Double(progress))

        HStack {
          axisLabel("1")
          Spacer()
          axisLabel("\(pace.daysInMonth)")
        }
        .frame(width: size.width, height: labelHeight)
        .offset(y: size.height - labelHeight)
        if pace.day > 3, pace.day < pace.daysInMonth - 3 {
          axisLabel("Today")
            .position(x: todayPoint.x, y: size.height - labelHeight / 2)
        }
      }
    }
    .onAppear {
      guard progress < 1 else { return }
      if reduceMotion {
        progress = 1
      } else {
        withAnimation(Theme.Motion.chart) { progress = 1 }
      }
    }
  }

  private func axisLabel(_ text: String) -> some View {
    Text(text)
      .font(.caption2)
      // The label band is a fixed height.
      .dynamicTypeSize(...DynamicTypeSize.xLarge)
      .foregroundStyle(.secondary)
      .monospacedDigit()
      .fixedSize()
  }
}
