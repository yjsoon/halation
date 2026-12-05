import SwiftUI

/// Range selection shared by the Reflect detail screens: a single month with
/// stepper arrows, a named preset, or a custom from/to pair — the same
/// choices as the web filter rail.
struct ReportRange: Equatable {
  enum Mode: String, CaseIterable, Identifiable {
    case month = "Month"
    case preset = "Preset"
    case custom = "Custom"

    var id: String { rawValue }
  }

  var mode: Mode = .month
  var monthAnchor = Date.now.startOfMonth()
  var preset: ReportPreset = .lastThreeMonths
  var customFrom = Date.now.startOfMonth()
  var customTo = Date.now

  /// `nil` means unbounded, e.g. the All Time preset.
  var fromISO: String? {
    switch mode {
    case .month:
      return monthAnchor.startOfMonth().isoDateString
    case .preset:
      return preset.range().from?.isoDateString
    case .custom:
      return min(customFrom, customTo).isoDateString
    }
  }

  var toISO: String? {
    switch mode {
    case .month:
      return min(monthAnchor.endOfMonth(), Date.now).isoDateString
    case .preset:
      return preset.range().to?.isoDateString
    case .custom:
      return max(customFrom, customTo).isoDateString
    }
  }

  var label: String {
    switch mode {
    case .month:
      return monthAnchor.monthYearLabel
    case .preset:
      return preset.title
    case .custom:
      let from = min(customFrom, customTo).compactDateLabel
      let to = max(customFrom, customTo).compactDateLabel
      return from == to ? from : "\(from) – \(to)"
    }
  }

  /// The drill-down window for register links; nil when unbounded.
  var dateRange: ClosedRange<String>? {
    guard let from = fromISO, let to = toISO, from <= to else {
      return nil
    }
    return from ... to
  }

  /// Cache key for `.task(id:)` refetching.
  var key: String {
    "\(mode.rawValue)|\(fromISO ?? "open")|\(toISO ?? "open")"
  }
}

/// Account/category scoping shared by the Reflect detail screens, mirroring
/// the web filter rail's multi-selects. Empty means "all".
struct ReportScope: Equatable {
  var accountIDs: Set<String> = []
  var categoryIDs: Set<String> = []

  var isActive: Bool {
    !accountIDs.isEmpty || !categoryIDs.isEmpty
  }

  var key: String {
    accountIDs.sorted().joined(separator: ",") + "|" + categoryIDs.sorted().joined(separator: ",")
  }
}

/// Range, grouping, and scope as one chip row — no stacked segmented controls.
struct ReportFilterBar: View {
  var range: Binding<ReportRange>?
  var interval: Binding<ReportInterval>?
  var intervalChoices: [ReportInterval] = []
  var group: Binding<RewardGroupBy>?
  @Binding var scope: ReportScope
  var showsCategories = false

  @State private var isPickingAccounts = false
  @State private var isPickingCategories = false

  init(
    range: Binding<ReportRange>? = nil,
    interval: Binding<ReportInterval>? = nil,
    intervalChoices: [ReportInterval] = [],
    group: Binding<RewardGroupBy>? = nil,
    scope: Binding<ReportScope>,
    showsCategories: Bool = false
  ) {
    self.range = range
    self.interval = interval
    self.intervalChoices = intervalChoices
    self.group = group
    _scope = scope
    self.showsCategories = showsCategories
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      WrappingHStack(spacing: 8) {
        if let range {
          ReportRangeMenu(range: range)
        }
        if let interval {
          ReportIntervalMenu(interval: interval, choices: intervalChoices)
        }
        if let group {
          RewardGroupMenu(group: group)
        }
        chip(label: accountsLabel, isActive: !scope.accountIDs.isEmpty) {
          isPickingAccounts = true
        }
        if showsCategories {
          chip(label: categoriesLabel, isActive: !scope.categoryIDs.isEmpty) {
            isPickingCategories = true
          }
        }
        if scope.isActive {
          Button {
            scope = ReportScope()
          } label: {
            Label("Clear", systemImage: "xmark.circle.fill")
              .font(.footnote.weight(.medium))
              .foregroundStyle(Theme.accent)
              .padding(.horizontal, 6)
              .padding(.vertical, 7)
              .contentShape(Capsule())
          }
          .buttonStyle(.pressable)
          .transition(.opacity.combined(with: .scale(scale: 0.8)))
        }
      }

      if let range, range.wrappedValue.mode != .preset {
        ReportRangeAccessory(range: range)
          .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
    .animation(Theme.Motion.standard, value: range?.wrappedValue.mode)
    .animation(Theme.Motion.standard, value: scope.isActive)
    .sheet(isPresented: $isPickingAccounts) {
      AccountScopePicker(selection: $scope.accountIDs)
        .blocksCapturePresentation()
    }
    .sheet(isPresented: $isPickingCategories) {
      CategoryScopePicker(selection: $scope.categoryIDs)
        .blocksCapturePresentation()
    }
  }

  private var accountsLabel: String {
    scope.accountIDs.isEmpty
      ? "All Accounts"
      : "\(scope.accountIDs.count) Account\(scope.accountIDs.count == 1 ? "" : "s")"
  }

  private var categoriesLabel: String {
    scope.categoryIDs.isEmpty
      ? "All Categories"
      : "\(scope.categoryIDs.count) Categor\(scope.categoryIDs.count == 1 ? "y" : "ies")"
  }

  private func chip(label: String, isActive: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      FilterChip(label: label, isActive: isActive)
    }
    .buttonStyle(.pressable)
    .accessibilityLabel(label)
  }
}

/// One menu for window length: a calendar month, a named preset, or custom dates.
struct ReportRangeMenu: View {
  @Binding var range: ReportRange

  var body: some View {
    Menu {
      Button {
        range.mode = .month
      } label: {
        menuRow("Choose a month", selected: range.mode == .month)
      }
      Section {
        ForEach(ReportPreset.allCases) { preset in
          Button {
            range.mode = .preset
            range.preset = preset
          } label: {
            menuRow(preset.title, selected: range.mode == .preset && range.preset == preset)
          }
        }
      }
      Button {
        range.mode = .custom
      } label: {
        menuRow("Custom dates", selected: range.mode == .custom)
      }
    } label: {
      FilterChip(label: range.label)
    }
    .accessibilityLabel("Date range, \(range.label)")
  }
}

/// Stepper or from/to dates; hidden while a named preset is selected.
struct ReportRangeAccessory: View {
  @Binding var range: ReportRange

  var body: some View {
    switch range.mode {
    case .month:
      MonthStepper(monthAnchor: $range.monthAnchor)
    case .preset:
      EmptyView()
    case .custom:
      HStack(spacing: 12) {
        DatePicker("From", selection: $range.customFrom, in: ...Date.now, displayedComponents: .date)
          .labelsHidden()
        Text("–")
          .foregroundStyle(.secondary)
        DatePicker("To", selection: $range.customTo, in: ...Date.now, displayedComponents: .date)
          .labelsHidden()
      }
      .frame(maxWidth: .infinity)
    }
  }
}

/// Grouping menu (week / month / year). A chip, not a second segmented control.
struct ReportIntervalMenu: View {
  @Binding var interval: ReportInterval
  let choices: [ReportInterval]

  var body: some View {
    Menu {
      Picker("Group by", selection: $interval) {
        ForEach(choices) { choice in
          Text(choice.title).tag(choice)
        }
      }
    } label: {
      FilterChip(label: interval.title)
    }
    .accessibilityLabel("Group by, \(interval.title)")
  }
}

struct RewardGroupMenu: View {
  @Binding var group: RewardGroupBy

  var body: some View {
    Menu {
      Picker("Group", selection: $group) {
        ForEach(RewardGroupBy.allCases) { choice in
          Text(choice.title).tag(choice)
        }
      }
    } label: {
      FilterChip(label: group.title)
    }
    .accessibilityLabel("Group, \(group.title)")
  }
}

private func menuRow(_ title: String, selected: Bool) -> some View {
  Label {
    Text(title)
  } icon: {
    if selected {
      Image(systemName: "checkmark")
    }
  }
}


/// Multi-select over open accounts; empty selection means "all accounts".
/// `candidateIDs` narrows the list (closed accounts included), e.g. to the
/// accounts that have reward cards.
struct AccountScopePicker: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Binding var selection: Set<String>
  var candidateIDs: Set<String>? = nil

  private var accounts: [Account] {
    guard let candidateIDs, !candidateIDs.isEmpty else { return model.openAccounts }
    return model.accounts.filter { candidateIDs.contains($0.id) && !$0.deleted }
  }

  var body: some View {
    NavigationStack {
      List {
        Button {
          selection = []
        } label: {
          HStack {
            Text("All Accounts")
              .foregroundStyle(Theme.textPrimary)
            Spacer()
            if selection.isEmpty {
              Image(systemName: "checkmark")
                .foregroundStyle(Theme.accent)
            }
          }
        }

        Section {
          ForEach(accounts) { account in
            Button {
              toggle(account.id)
            } label: {
              HStack {
                Text(account.name)
                  .foregroundStyle(Theme.textPrimary)
                Spacer()
                if selection.contains(account.id) {
                  Image(systemName: "checkmark")
                    .foregroundStyle(Theme.accent)
                }
              }
            }
          }
        }
      }
      .listStyle(.insetGrouped)
      .scrollContentBackground(.hidden)
      .background(Theme.canvas)
      .navigationTitle("Accounts")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            dismiss()
          }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }

  private func toggle(_ id: String) {
    if selection.contains(id) {
      selection.remove(id)
    } else {
      selection.insert(id)
    }
  }
}

/// Multi-select over categories (plus the Uncategorised pseudo-category);
/// empty selection means "all categories". Bookkeeping groups sit at the end,
/// as in the web filter rail.
struct CategoryScopePicker: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Binding var selection: Set<String>
  @State private var searchText = ""

  var body: some View {
    NavigationStack {
      List {
        if trimmedSearch.isEmpty {
          Button {
            selection = []
          } label: {
            HStack {
              Text("All Categories")
                .foregroundStyle(Theme.textPrimary)
              Spacer()
              if selection.isEmpty {
                Image(systemName: "checkmark")
                  .foregroundStyle(Theme.accent)
              }
            }
          }
        }

        ForEach(visibleGroups) { group in
          Section(group.name) {
            ForEach(group.categories.filter(matches)) { category in
              row(id: category.id, name: category.name)
            }
          }
        }

        if matchesUncategorised {
          Section("Needs a Category") {
            row(id: CategoryGroup.uncategorisedCategoryID, name: "Uncategorised")
          }
        }
      }
      .listStyle(.insetGrouped)
      .scrollContentBackground(.hidden)
      .background(Theme.canvas)
      .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search categories")
      .navigationTitle("Categories")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            dismiss()
          }
        }
      }
    }
    .presentationDetents([.medium, .large])
  }

  private var trimmedSearch: String {
    searchText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func matches(_ category: Category) -> Bool {
    trimmedSearch.isEmpty || category.name.localizedStandardContains(trimmedSearch)
  }

  private var matchesUncategorised: Bool {
    trimmedSearch.isEmpty || "Uncategorised".localizedStandardContains(trimmedSearch)
  }

  private var visibleGroups: [CategoryGroup] {
    let live = model.categoryGroups.filter { group in
      !group.deleted && group.categories.contains { !$0.deleted && matches($0) }
    }
    let primary = live.filter { !$0.isQuiet }
    let quiet = live.filter(\.isQuiet)
    return primary + quiet
  }

  private func row(id: String, name: String) -> some View {
    Button {
      if selection.contains(id) {
        selection.remove(id)
      } else {
        selection.insert(id)
      }
    } label: {
      HStack {
        Text(name)
          .foregroundStyle(Theme.textPrimary)
        Spacer()
        if selection.contains(id) {
          Image(systemName: "checkmark")
            .foregroundStyle(Theme.accent)
        }
      }
    }
  }
}

struct SpendingBreakdownDetailView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @ScaledMetric(relativeTo: .caption) private var percentageColumnWidth = 44.0
  @State private var range = ReportRange()
  @State private var scope = ReportScope()
  @State private var report: SpendingBreakdownReport?
  @State private var phase: LoadPhase = .idle
  @State private var fetchGate = ReportFetchGate()

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        ReportFilterBar(range: $range, scope: $scope, showsCategories: true)

        if let report {
          // Web parity: bookkeeping groups are excluded until asked, unless
          // an explicit category filter made the choice deliberate.
          let hideQuiet = !model.includeQuietSpending && scope.categoryIDs.isEmpty
          let split = ReflectMaths.split(report.groups)
          let rows = hideQuiet ? split.primary : split.primary + split.quiet
          // Net of refunds, same as the Month to Date card, so a category
          // refunded more than it spent stays negative and still counts.
          // Shares are of the money spent, so they add up to 100%.
          let total = rows.map(\.amount).saturatingSum()
          let spent = rows.map { max($0.amount, 0) }.saturatingSum()
          let excluded = report.total - total
          let transactionCount = rows.reduce(0) { $0 + $1.transactionCount }

          headlineCard(rows: rows, total: total, transactionCount: transactionCount)

          // Net of refunds the hidden categories can come to zero or less,
          // and the choice to include them is still there to make.
          if scope.categoryIDs.isEmpty, !split.quiet.isEmpty || model.includeQuietSpending {
            quietToggleNote(excluded: excluded)
          }

          if rows.isEmpty {
            ReflectMaths.emptyRange(title: "No Spending", systemImage: "chart.pie")
          } else {
            let maxAmount = max(rows.map { max($0.amount, 0) }.max() ?? 1, 1)
            ForEach(ReflectMaths.groupSections(rows)) { section in
              groupSection(section, spent: spent, maxAmount: maxAmount)
            }
          }
        } else {
          PhasePlaceholder(phase: phase) {
            await fetch()
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 24)
    }
    .background(Theme.canvas)
    .navigationTitle("Spending Breakdown")
    .navigationBarTitleDisplayMode(.inline)
    .task(id: range.key + "|" + scope.key) {
      await fetch()
    }
  }

  private func headlineCard(rows: [SpendingBreakdownGroup], total: Int, transactionCount: Int) -> some View {
    VStack(spacing: 10) {
      Text("Total Spending")
        .font(.subheadline)
        .foregroundStyle(.secondary)
      Text(MoneyCodec.displayString(for: total, currencyFormat: model.currencyFormat))
        .font(.largeTitle.weight(.bold))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .foregroundStyle(Theme.textPrimary)
        .rollingNumber(total)
      StackedShareBar(segments: ReflectMaths.shareSegments(rows, limit: 6))

      // Three abreast, then two by two and one per line at large sizes, as
      // the other reports' figures do.
      ReportStatRow(stats: [
        ReportStatRow.Stat(
          label: "Largest Line",
          value: rows.max { abs($0.amount) < abs($1.amount) }?.categoryName ?? "—",
          colour: Theme.textPrimary
        ),
        ReportStatRow.Stat(
          label: "Avg Transaction",
          value: transactionCount > 0
            ? MoneyCodec.displayString(for: total / transactionCount, currencyFormat: model.currencyFormat)
            : "—",
          colour: Theme.textPrimary
        ),
        ReportStatRow.Stat(label: "Transactions", value: "\(transactionCount)", colour: Theme.textPrimary),
      ])
      .padding(.top, 2)
    }
    .frame(maxWidth: .infinity)
    .padding(16)
    .cardSurface()
  }

  private func quietToggleNote(excluded: Int) -> some View {
    HStack(spacing: 6) {
      Text(
        model.includeQuietSpending
          ? "Including hidden & non-personal categories."
          : "\(MoneyCodec.displayString(for: excluded, currencyFormat: model.currencyFormat)) in hidden & non-personal categories excluded."
      )
      .font(.footnote)
      .foregroundStyle(.secondary)
      Button(model.includeQuietSpending ? "Exclude" : "Include") {
        withAnimation(Theme.Motion.standard) {
          model.setIncludeQuietSpending(!model.includeQuietSpending)
        }
      }
      .font(.footnote.weight(.semibold))
      .foregroundStyle(Theme.accent)
    }
    .padding(.horizontal, 4)
  }

  private func groupSection(_ section: SpendingGroupSection, spent: Int, maxAmount: Int) -> some View {
    // The header amount is the net. Its share is of the money spent, the
    // group's positive categories only, so the headers add up with the rows.
    let groupSpent = section.rows.map { max($0.amount, 0) }.saturatingSum()
    return VStack(alignment: .leading, spacing: 8) {
      MoneyRow { _ in
        Text(section.name)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Theme.textPrimary)
      } figure: { stacks in
        HStack {
          Text(MoneyCodec.displayString(for: section.amount, currencyFormat: model.currencyFormat))
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(Theme.textPrimary)
            .rollingNumber(section.amount)
            .moneyFigure(stacks)
          Text(spent > 0 && groupSpent > 0 ? shareLabel(Double(groupSpent) / Double(spent)) : "0%")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(width: percentageColumnWidth, alignment: .trailing)
        }
      }
      .padding(.horizontal, 4)

      VStack(spacing: 0) {
        ForEach(section.rows.enumerated(), id: \.element.id) { index, group in
          NavigationLink {
            RegisterView(
              scope: .all,
              categoryID: group.categoryID,
              dateRange: range.dateRange,
              accountIDs: scope.accountIDs.isEmpty ? nil : scope.accountIDs
            )
          } label: {
            categoryRow(group, spent: spent, maxAmount: maxAmount)
          }
          .buttonStyle(.cardRow)
          if index < section.rows.count - 1 {
            Divider().padding(.leading, 16)
          }
        }
      }
      .cardSurface()
    }
  }

  private func categoryRow(_ group: SpendingBreakdownGroup, spent: Int, maxAmount: Int) -> some View {
    let amount = group.amount
    let share = spent > 0 && amount > 0 ? Double(amount) / Double(spent) : 0
    let name = Text(group.categoryName)
      .font(.subheadline)
      .foregroundStyle(Theme.textPrimary)
    let figure = Text(MoneyCodec.displayString(for: amount, currencyFormat: model.currencyFormat))
      .font(.subheadline)
      .monospacedDigit()
      .foregroundStyle(Theme.textPrimary)
      .rollingNumber(amount)
    // A category refunded more than it spent has no bar, not a stub.
    let meter = ShareMeter(fraction: Double(amount) / Double(max(maxAmount, 1)), colour: amount > 0 ? Theme.accent : .clear)
      .frame(width: 120, height: 6)
    let shareAndCount = HStack(spacing: 8) {
      Text(amount > 0 ? shareLabel(share) : "0%")
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize()
      Text("· \(group.transactionCount) txn\(group.transactionCount == 1 ? "" : "s")")
        .font(.caption)
        .foregroundStyle(.tertiary)
        .fixedSize()
    }
    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .top, spacing: 12) {
        if dynamicTypeSize.isAccessibilitySize {
          VStack(alignment: .leading, spacing: 2) {
            name
            figure
          }
          Spacer(minLength: 12)
        } else {
          name
          Spacer(minLength: 12)
          figure
            .layoutPriority(1)
        }
        Image(systemName: "chevron.forward")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
      }
      // Under the name and the amount, not beside the amount: sharing the
      // amount's line left the share and count too little room on a narrow
      // card, and they wrapped a character at a time at larger text sizes.
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          meter
          shareAndCount
        }
        VStack(alignment: .leading, spacing: 4) {
          meter
          shareAndCount
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 11)
    .contentShape(Rectangle())
  }

  private func shareLabel(_ share: Double) -> String {
    let percent = share * 100
    return percent < 1 ? "< 1%" : "\(Int(percent.rounded()))%"
  }

  private func fetch() async {
    let token = fetchGate.begin()
    phase = .loading
    do {
      // The Month to Date card is net of refunds and opens this screen, so
      // the same window has to use the same rule. Other ranges keep it too:
      // spending here is net, and a refund-only category can be negative.
      let next = try await model.apiClient.fetchSpendingBreakdown(
        planID: model.settings.planID,
        from: range.fromISO,
        to: range.toISO,
        accountIDs: Array(scope.accountIDs),
        categoryIDs: Array(scope.categoryIDs),
        netRefunds: true
      )
      guard fetchGate.mayCommit(token) else { return }
      withAnimation(Theme.Motion.arrive) {
        report = next
        phase = .loaded
      }
    } catch {
      guard fetchGate.mayCommit(token) else { return }
      // Drop the previous window's figures so they never sit under the new
      // filter chips; the placeholder offers Retry instead.
      withAnimation(Theme.Motion.arrive) {
        report = nil
        phase = .failed(error.localizedDescription)
      }
    }
  }
}

/// Pure helpers shared by the Net Worth card and detail screen.
enum NetWorthMaths {
  struct AccountGroup: Identifiable {
    enum Kind {
      case assets
      case debts
      case empty
    }

    let kind: Kind
    let total: Int
    let accounts: [NetWorthAccount]

    var id: String { title }

    var title: String {
      switch kind {
      case .assets: "Assets"
      case .debts: "Debts"
      case .empty: "Zero balance"
      }
    }
  }

  /// Accounts in credit, then accounts owing, then empty ones, each largest
  /// first. The first two totals are the headline's Assets and Debts.
  static func groups(_ accounts: [NetWorthAccount]) -> [AccountGroup] {
    let bySize = accounts.sorted { abs($0.balance) > abs($1.balance) }
    let assets = bySize.filter { $0.balance > 0 }
    let debts = bySize.filter { $0.balance < 0 }
    let empty = bySize.filter { $0.balance == 0 }
    var groups: [AccountGroup] = []
    if !assets.isEmpty {
      groups.append(AccountGroup(kind: .assets, total: assets.map(\.balance).saturatingSum(), accounts: assets))
    }
    if !debts.isEmpty {
      groups.append(AccountGroup(kind: .debts, total: debts.map(\.balance).saturatingSum(), accounts: debts))
    }
    if !empty.isEmpty {
      groups.append(AccountGroup(kind: .empty, total: 0, accounts: empty))
    }
    return groups
  }

  /// The accounts worth a row. Closed accounts stay in the series for the
  /// periods they held a balance, but a settled one has nothing to list.
  static func listed(_ accounts: [NetWorthAccount]) -> [NetWorthAccount] {
    accounts.filter { $0.closed != true || $0.balance != 0 }
  }

  /// Assets and debts as shares of everything held, for one stacked bar.
  static func shares(assets: Int, debts: Int) -> [(isDebt: Bool, fraction: Double)] {
    let owed = Double(debts.magnitude)
    let held = Double(assets) + owed
    guard held > 0 else {
      return []
    }
    var shares: [(isDebt: Bool, fraction: Double)] = []
    if assets > 0 {
      shares.append((false, Double(assets) / held))
    }
    if owed > 0 {
      shares.append((true, owed / held))
    }
    return shares
  }

  /// `amount` against the largest of its peers, for a row's meter.
  static func meterFraction(_ amount: Int, largest: Int) -> Double {
    guard largest > 0 else {
      return 0
    }
    return min(Double(amount.magnitude) / Double(largest.magnitude), 1)
  }

  /// A chart value back to milliunits, clamped instead of trapping.
  static func milliunits(_ value: Double) -> Int {
    Int(exactly: value.rounded()) ?? (value < 0 ? Int.min : Int.max)
  }

  /// A tick label for a net worth axis drawn in milliunits.
  static func axisLabel(_ value: Double, step: Double, currencyFormat: CurrencyFormat?) -> String {
    MoneyCodec.compactDisplayString(
      for: milliunits(value), resolution: milliunits(step), currencyFormat: currencyFormat
    )
  }

  /// `latest - earlier`, or nil when the difference would overflow.
  static func change(from earlier: Int, to latest: Int) -> Int? {
    let difference = latest.subtractingReportingOverflow(earlier)
    return difference.overflow ? nil : difference.partialValue
  }

  /// The change as a share of where it started, only when it started in
  /// credit: a move from a debt or from nothing has no honest percentage.
  static func percentChange(from earlier: Int, to latest: Int) -> Double? {
    guard earlier > 0, let change = change(from: earlier, to: latest) else {
      return nil
    }
    return Double(change) / Double(earlier)
  }

  /// "+3.3%" or "-1.2%"; a flat window reads "0.0%".
  static func percentLabel(_ fraction: Double) -> String {
    let label = fraction.formatted(.percent.precision(.fractionLength(1)))
    return fraction > 0 ? "+\(label)" : label
  }

  /// True when a month or year period was cut short by the window's end, so
  /// its figure is a balance part-way through, not the period's close.
  /// Weekly rows name their end date instead, and a day is never partial.
  static func isPartial(_ period: NetWorthPeriod, interval: ReportInterval) -> Bool {
    guard let end = Date(isoDateString: period.endDate) else {
      return false
    }
    switch interval {
    case .month:
      // The server's months are Gregorian whatever calendar the device uses.
      return period.endDate != end.endOfMonth(calendar: Calendar(identifier: .gregorian)).isoDateString
    case .year:
      return !period.endDate.hasSuffix("-12-31")
    case .week, .day:
      return false
    }
  }

  /// "October 2026", "October 2026 · to 23 Oct", "Week to 18 Oct 2026".
  static func historyTitle(_ period: NetWorthPeriod, interval: ReportInterval) -> (title: String, note: String?) {
    if interval == .week {
      return ("Week to \(LedgerDate.shortDateString(fromISO: period.endDate))", nil)
    }
    let title = LedgerDate.periodLabel(period.period)
    return (title, isPartial(period, interval: interval) ? "to \(LedgerDate.dayMonthString(fromISO: period.endDate))" : nil)
  }
}

struct NetWorthDetailView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var range = ReportRange(mode: .preset, preset: .lastTwelveMonths)
  @State private var scope = ReportScope()
  @State private var interval: ReportInterval = .month
  @State private var report: NetWorthReport?
  /// The grouping the shown report was fetched with: the chip can change
  /// before the next report lands, and the old rows keep their own titles.
  @State private var reportInterval: ReportInterval = .month
  /// Whether the shown report was fetched for chosen accounts only.
  @State private var reportScoped = false
  @State private var phase: LoadPhase = .idle
  @State private var fetchGate = ReportFetchGate()

  var body: some View {
    let today = Date.now.isoDateString
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        ReportFilterBar(range: $range, interval: $interval, intervalChoices: [.week, .month, .year], scope: $scope)

        if let report, let latest = report.periods.last, !latest.accounts.isEmpty {
          headlineCard(report: report, latest: latest)

          Text(latest.endDate == today
            ? "Accounts"
            : "Accounts · as at \(LedgerDate.shortDateString(fromISO: latest.endDate))")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 4)
          accountsCard(latest: latest)

          Text("History")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, 4)
          historyCard(report: report)
        } else if let report, !report.periods.isEmpty, !reportScoped {
          // Every period carries the same accounts, so none in the latest
          // means none at all: an empty ledger, not an empty window.
          ContentUnavailableView(
            "No Accounts Yet",
            systemImage: "building.columns",
            description: Text("Net worth adds up your account balances. Add an account to start a history.")
          )
        } else if report != nil, phase != .loading {
          ReflectMaths.emptyRange(title: "No Net Worth History", systemImage: "chart.bar")
        } else {
          PhasePlaceholder(phase: phase) {
            await fetch()
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 24)
    }
    .background(Theme.canvas)
    .navigationTitle("Net Worth")
    .navigationBarTitleDisplayMode(.inline)
    .task(id: range.key + "|" + scope.key + "|" + interval.rawValue) {
      await fetch()
    }
  }

  private func headlineCard(report: NetWorthReport, latest: NetWorthPeriod) -> some View {
    let groups = NetWorthMaths.groups(latest.accounts)
    let assets = groups.first { $0.kind == .assets }?.total ?? 0
    let debts = groups.first { $0.kind == .debts }?.total ?? 0
    let previous = report.periods.dropLast().last
    let change = previous.flatMap { NetWorthMaths.change(from: $0.netWorth, to: latest.netWorth) }
    // The first period's figure is its closing balance, so the window's
    // movement starts there; with two periods it is the step shown above.
    let first = report.periods.count > 2 ? report.periods.first : nil
    let windowChange = first.flatMap { NetWorthMaths.change(from: $0.netWorth, to: latest.netWorth) }
    let windowPercent = first.flatMap { NetWorthMaths.percentChange(from: $0.netWorth, to: latest.netWorth) }

    return VStack(spacing: 10) {
      Text("Net Worth · as at \(LedgerDate.friendlyString(fromISO: latest.endDate))")
        .font(.subheadline)
        .foregroundStyle(.secondary)
      Text(MoneyCodec.displayString(for: latest.netWorth, currencyFormat: model.currencyFormat))
        .font(.largeTitle.weight(.bold))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .foregroundStyle(Theme.textPrimary)
        .rollingNumber(latest.netWorth)
      if let previous, let change {
        Text("\(MoneyCodec.signedDisplayString(for: change, currencyFormat: model.currencyFormat)) since \(LedgerDate.shortDateString(fromISO: previous.endDate))")
          .font(.footnote.weight(.medium))
          .monospacedDigit()
          .foregroundStyle(Theme.signedReportColour(change))
          .rollingNumber(change)
      }
      let assetsFigure = VStack(spacing: 2) {
        Text("Assets")
          .font(.caption)
          .foregroundStyle(Theme.accent)
        Text(MoneyCodec.displayString(for: assets, currencyFormat: model.currencyFormat))
          .font(.subheadline.weight(.semibold))
          .monospacedDigit()
          .foregroundStyle(Theme.textPrimary)
          .rollingNumber(assets)
          .lineLimit(1)
          .minimumScaleFactor(0.5)
      }
      let debtsFigure = VStack(spacing: 2) {
        Text("Debts")
          .font(.caption)
          .foregroundStyle(Theme.outflow)
        Text(MoneyCodec.displayString(for: debts, currencyFormat: model.currencyFormat))
          .font(.subheadline.weight(.semibold))
          .monospacedDigit()
          .foregroundStyle(Theme.textPrimary)
          .rollingNumber(debts)
          .lineLimit(1)
          .minimumScaleFactor(0.5)
      }
      // Side by side while both figures fit on one line; otherwise Debts
      // goes under Assets, so no figure breaks inside the number.
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 24) {
          assetsFigure
          debtsFigure
        }
        VStack(spacing: 8) {
          assetsFigure
          debtsFigure
        }
      }
      // How much of what is held is owed: the two figures as one bar.
      let shares = NetWorthMaths.shares(assets: assets, debts: debts)
      if !shares.isEmpty {
        StackedShareBar(segments: shares.map { (colour: $0.isDebt ? Theme.outflow : Theme.accent, fraction: $0.fraction) }, height: 8)
          .frame(maxWidth: 240)
          .accessibilityHidden(true)
      }
      // One period has no trend to draw; the figures above say it all.
      if report.periods.count > 1 {
        TrendChart(
          values: report.periods.map { Double($0.netWorth) },
          labels: LedgerDate.periodAxisLabels(report.periods.map(\.period)),
          voice: .money("Net worth", periods: report.periods.map(\.period), currencyFormat: model.currencyFormat),
          axisLabel: { NetWorthMaths.axisLabel($0, step: $1, currencyFormat: model.currencyFormat) },
          height: 120,
          minimumSpan: 1000
        )
      }
      if let first, let windowChange {
        let percent = windowPercent.map { " (\(NetWorthMaths.percentLabel($0)))" } ?? ""
        Text("\(MoneyCodec.signedDisplayString(for: windowChange, currencyFormat: model.currencyFormat))\(percent) since \(LedgerDate.shortDateString(fromISO: first.endDate))")
          .font(.caption)
          .monospacedDigit()
          .foregroundStyle(.secondary)
      }
    }
    .frame(maxWidth: .infinity)
    .padding(16)
    .cardSurface()
  }

  private func accountsCard(latest: NetWorthPeriod) -> some View {
    let listed = NetWorthMaths.listed(latest.accounts)
    let groups = NetWorthMaths.groups(listed)
    let largest = listed.map { Int(clamping: $0.balance.magnitude) }.max() ?? 0
    return VStack(spacing: 0) {
      ForEach(groups) { group in
        accountGroupHeader(group)
        ForEach(group.accounts.enumerated(), id: \.element.id) { index, account in
          accountLink(account, largest: largest)
          if index < group.accounts.count - 1 {
            Divider().padding(.leading, 16)
          }
        }
      }
    }
    .cardSurface()
  }

  private func accountGroupHeader(_ group: NetWorthMaths.AccountGroup) -> some View {
    let colour: Color = switch group.kind {
    case .assets: Theme.accent
    case .debts: Theme.outflow
    case .empty: .secondary
    }
    return MoneyRow { _ in
      Text(group.title)
        .foregroundStyle(colour)
    } figure: { stacks in
      if group.kind != .empty {
        Text(MoneyCodec.displayString(for: group.total, currencyFormat: model.currencyFormat))
          .monospacedDigit()
          .foregroundStyle(Theme.textPrimary)
          .moneyFigure(stacks)
      }
    }
    .font(.footnote.weight(.semibold))
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(Theme.surfaceMuted.opacity(0.6))
    .accessibilityElement(children: .combine)
  }

  /// Each row opens the account's register when the account is known here,
  /// closed or not; one the model has not loaded still lists, without the link.
  @ViewBuilder
  private func accountLink(_ account: NetWorthAccount, largest: Int) -> some View {
    if model.accounts.contains(where: { $0.id == account.accountID }) {
      NavigationLink {
        RegisterView(scope: .account(account.accountID))
      } label: {
        accountRow(account, largest: largest, linked: true)
      }
      .buttonStyle(.cardRow)
    } else {
      accountRow(account, largest: largest, linked: false)
    }
  }

  /// Name over a meter against the largest balance listed, so the eye can
  /// weigh the accounts without reading every figure.
  private func accountRow(_ account: NetWorthAccount, largest: Int, linked: Bool) -> some View {
    let balance = Text(MoneyCodec.displayString(for: account.balance, currencyFormat: model.currencyFormat))
      .font(.subheadline)
      .monospacedDigit()
      .foregroundStyle(account.balance == 0 ? .secondary : Theme.amountColour(account.balance))
      .lineLimit(1)
      .minimumScaleFactor(0.5)
    let name = VStack(alignment: .leading, spacing: 6) {
      Text(account.accountName)
        .font(.subheadline)
        .foregroundStyle(Theme.textPrimary)
        .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
      if account.balance != 0 {
        ShareMeter(
          fraction: NetWorthMaths.meterFraction(account.balance, largest: largest),
          colour: account.balance < 0 ? Theme.outflow : Theme.accent
        )
        // Up to 120pt, never a hard minimum: a long figure at a large text
        // size takes the width it needs and the meter gives way.
        .frame(maxWidth: 120, alignment: .leading)
        .frame(height: 6)
      }
    }
    // Name and balance are laid out before the spacer, so a name never
    // wraps while there is room beside it.
    return HStack {
      if dynamicTypeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 4) {
          name
          balance
        }
      } else {
        // The balance keeps its full width and is sized first; the name
        // takes the rest and wraps only when that is not enough.
        name
          .layoutPriority(1)
        Spacer()
        balance
          .fixedSize()
          .layoutPriority(1)
      }
      if linked {
        if dynamicTypeSize.isAccessibilitySize {
          Spacer()
        }
        Image(systemName: "chevron.forward")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.tertiary)
          .accessibilityHidden(true)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 11)
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
  }

  private func historyCard(report: NetWorthReport) -> some View {
    let periods = Array(report.periods.reversed())
    let deltas = periods.indices.map { index -> Int? in
      guard index + 1 < periods.count else { return nil }
      return NetWorthMaths.change(from: periods[index + 1].netWorth, to: periods[index].netWorth)
    }
    let largestDelta = deltas.compactMap { $0.map { Int(clamping: $0.magnitude) } }.max() ?? 0
    return VStack(spacing: 0) {
      ForEach(periods.enumerated(), id: \.element.id) { index, period in
        historyRow(period, delta: deltas[index], largestDelta: largestDelta)
        if index < periods.count - 1 {
          Divider().padding(.leading, 16)
        }
      }
    }
    .cardSurface()
  }

  /// Period over a meter of its change against the window's largest, so
  /// the strong and weak months stand out down the list.
  private func historyRow(_ period: NetWorthPeriod, delta: Int?, largestDelta: Int) -> some View {
    let heading = NetWorthMaths.historyTitle(period, interval: reportInterval)
    // The note holds together, so a tight row breaks before the dot
    // ("October 2026" over "· to 23 Oct") rather than inside it.
    let note = heading.note.map { " ·\u{00A0}" + $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
    let title = VStack(alignment: .leading, spacing: 6) {
      (Text(heading.title).foregroundStyle(Theme.textPrimary)
        + Text(note ?? "").foregroundStyle(.secondary))
        .font(.subheadline)
      if let delta, delta != 0 {
        ShareMeter(
          fraction: NetWorthMaths.meterFraction(delta, largest: largestDelta),
          colour: delta < 0 ? Theme.outflow : Theme.inflow
        )
        .frame(maxWidth: 120, alignment: .leading)
        .frame(height: 6)
      }
    }
    let figures = VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
      Text(MoneyCodec.displayString(for: period.netWorth, currencyFormat: model.currencyFormat))
        .font(.subheadline.weight(.medium))
        .monospacedDigit()
        .foregroundStyle(Theme.textPrimary)
      if let delta {
        Text(MoneyCodec.signedDisplayString(for: delta, currencyFormat: model.currencyFormat))
          .font(.caption)
          .monospacedDigit()
          .foregroundStyle(Theme.signedReportColour(delta))
      }
    }
    return Group {
      if dynamicTypeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 4) {
          title
          figures
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        HStack {
          title
            .layoutPriority(1)
          Spacer()
          figures
            .fixedSize()
            .layoutPriority(1)
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 11)
    .accessibilityElement(children: .combine)
  }

  private func fetch() async {
    let token = fetchGate.begin()
    // What this request asks for, kept with its report: the chips can move
    // again before the reply lands.
    let requestedInterval = interval
    let requestedScope = scope
    phase = .loading
    do {
      let next = try await model.apiClient.fetchNetWorth(
        planID: model.settings.planID,
        from: range.fromISO,
        // All Time sends no end date; the server would fill in today in UTC,
        // which in Singapore is yesterday until 8am.
        to: range.toISO ?? Date.now.isoDateString,
        interval: requestedInterval,
        accountIDs: Array(requestedScope.accountIDs),
        includeClosedAccounts: true
      )
      guard fetchGate.mayCommit(token) else { return }
      withAnimation(Theme.Motion.arrive) {
        report = next
        reportInterval = requestedInterval
        reportScoped = !requestedScope.accountIDs.isEmpty
        phase = .loaded
      }
    } catch {
      guard fetchGate.mayCommit(token) else { return }
      // Drop the previous window's figures so they never sit under the new
      // filter chips; the placeholder offers Retry instead.
      withAnimation(Theme.Motion.arrive) {
        report = nil
        phase = .failed(error.localizedDescription)
      }
    }
  }
}

struct IncomeVsSpendingDetailView: View {
  /// A report with the window it was fetched for. The rows are zero-filled
  /// against these, never against the filter bar's current values, so a
  /// change of interval or range does not re-slice the old report with the
  /// new keys while the refetch runs.
  private struct Loaded {
    var report: IncomeVsSpendingReport
    var interval: ReportInterval
    var from: String?
    var to: String?
    var scope: ReportScope
    /// The `fetchKey` this was fetched under.
    var key: String

    /// Chronological, zero-filled rows.
    var rows: [IncomeVsSpendingMaths.PeriodRow] {
      IncomeVsSpendingMaths.zeroFill(periods: report.periods, interval: interval, from: from, to: to)
    }
  }

  @Environment(AppModel.self) private var model
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var range = ReportRange(mode: .preset, preset: .yearToDate)
  @State private var scope = ReportScope()
  @State private var interval: ReportInterval = .month
  @State private var loaded: Loaded?
  @State private var phase: LoadPhase = .idle
  @State private var fetchGate = ReportFetchGate()

  /// Day and week groupings are only offered for windows short enough to
  /// read; a longer window falls back to the finest grouping it allows.
  private var intervalChoices: [ReportInterval] {
    IncomeVsSpendingMaths.allowedIntervals(from: range.fromISO, to: range.toISO)
  }

  /// `interval` is committed to the fallback in `onChange(of: intervalChoices)`;
  /// this covers the render in between so the fetch never asks for a grouping
  /// the window does not offer.
  private var effectiveInterval: ReportInterval {
    IncomeVsSpendingMaths.effectiveInterval(interval, allowed: intervalChoices)
  }

  private var fetchKey: String {
    range.key + "|" + scope.key + "|" + effectiveInterval.rawValue
  }

  var body: some View {
    let chronological = loaded?.rows ?? []
    let filled = Array(chronological.reversed())
    let barScale = IncomeVsSpendingMaths.barScale(rows: chronological)
    let shownInterval = loaded?.interval ?? effectiveInterval
    let sections = IncomeVsSpendingMaths.yearSections(rows: filled)
    // Year rows already name their year; a header above each would repeat it.
    let showYears = shownInterval != .year && Set(sections.map(\.year)).count > 1
    // Dim only while a different window loads. The silent refetch on
    // reappearing (same key) keeps the screen as it is.
    let stale = phase == .loading && loaded != nil && loaded?.key != fetchKey
    let settled = phase != .loading || loaded?.key == fetchKey
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 16, pinnedViews: showYears ? [.sectionHeaders] : []) {
        ReportFilterBar(
          range: $range,
          interval: $interval,
          intervalChoices: intervalChoices,
          scope: $scope,
          showsCategories: true
        )

        if let loaded, !loaded.report.periods.isEmpty {
          // While a new window loads, the last one stays readable but dimmed;
          // its rows still describe the window they were fetched for.
          dimmed(totalsCard(loaded, chronological: chronological), stale)
          if showYears {
            ForEach(sections) { section in
              Section {
                dimmed(periodList(section.rows, allRows: filled, interval: shownInterval, scope: loaded.scope, barScale: barScale), stale)
              } header: {
                yearHeader(section, stale: stale)
              }
            }
          } else {
            dimmed(periodList(filled, allRows: filled, interval: shownInterval, scope: loaded.scope, barScale: barScale), stale)
          }
        } else if loaded != nil, settled {
          ReflectMaths.emptyRange(title: "No Income or Spending", systemImage: "chart.bar")
        } else {
          PhasePlaceholder(phase: phase) {
            await fetch()
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 24)
    }
    .background(Theme.canvas)
    .navigationTitle("Income vs Spending")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        IncomeVsSpendingInfoButton()
      }
    }
    .task(id: fetchKey) {
      await fetch()
    }
    // A grouping the new window cannot show falls back for good, so the chip
    // and the stored choice agree and the old choice does not come back by
    // surprise when the window shrinks again.
    .onChange(of: intervalChoices) { _, choices in
      if !choices.contains(interval) {
        interval = IncomeVsSpendingMaths.effectiveInterval(interval, allowed: choices)
      }
    }
  }

  private func totalsCard(_ loaded: Loaded, chronological: [IncomeVsSpendingMaths.PeriodRow]) -> some View {
    let income = loaded.report.periods.map(\.income).saturatingSum()
    let spending = loaded.report.periods.map(\.spending).saturatingSum()
    let net = income - spending
    let saved = IncomeVsSpendingMaths.savingsRateLabel(net: net, income: income)
    var stats = [
      ReportStatRow.Stat(
        label: "Income",
        value: MoneyCodec.displayString(for: income, currencyFormat: model.currencyFormat),
        colour: income == 0 ? .secondary : Theme.inflow
      ),
      ReportStatRow.Stat(
        label: "Spending",
        value: MoneyCodec.displayString(for: spending, currencyFormat: model.currencyFormat),
        colour: spending == 0 ? .secondary : Theme.outflow
      ),
      ReportStatRow.Stat(
        label: "Net",
        value: MoneyCodec.signedDisplayString(for: net, currencyFormat: model.currencyFormat),
        colour: Theme.signedReportColour(net)
      ),
    ]
    // Under a category filter the figures cover only those categories, so
    // the ratio says nothing; the filter chips say what they cover.
    if loaded.scope.categoryIDs.isEmpty {
      stats.append(ReportStatRow.Stat(
        label: "Savings rate",
        value: saved,
        colour: saved == "—" ? .secondary : Theme.signedReportColour(net)
      ))
    }

    return VStack(alignment: .leading, spacing: 12) {
      ReportStatRow(stats: stats)

      // The chart reads the zero-filled rows so an empty month keeps its
      // place on the axis instead of the neighbours closing over it.
      // Days and weeks are labelled by their dates, as the rows are, not
      // by week number or a date that no column is wide enough for.
      let labels = loaded.interval == .week || loaded.interval == .day
        ? IncomeVsSpendingMaths.startDayAxisLabels(rows: chronological)
        : LedgerDate.periodAxisLabels(chronological.map(\.period))
      let names = loaded.interval == .week
        ? chronological.map { IncomeVsSpendingMaths.spanLabel(from: $0.from, to: $0.to) }
        : chronological.map { LedgerDate.spokenPeriodLabel($0.period) }
      PairedColumnChart(
        pairs: chronological.map { (Double($0.income), Double($0.spending)) },
        labels: labels,
        voice: .money("Income and spending", periodNames: names, currencyFormat: model.currencyFormat),
        height: 120
      )
      let legendLayout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(spacing: 16))
      legendLayout {
        legendDot(colour: Theme.inflow, label: "Income")
        legendDot(colour: Theme.outflow, label: "Spending")
      }
    }
    .padding(16)
    .cardSurface()
  }

  private func yearHeader(_ section: IncomeVsSpendingMaths.YearSection, stale: Bool) -> some View {
    HStack {
      Text(section.year)
      Spacer()
      Text("Net \(MoneyCodec.signedDisplayString(for: section.net, currencyFormat: model.currencyFormat))")
        .foregroundStyle(Theme.signedReportColour(section.net))
        .monospacedDigit()
    }
    .font(.footnote.weight(.semibold))
    .foregroundStyle(Theme.textPrimary)
    // The text dims with the rows it heads; the canvas stays opaque so the
    // pinned header still covers what scrolls under it.
    .opacity(stale ? 0.55 : 1)
    .animation(Theme.Motion.standard, value: stale)
    .padding(.horizontal, 4)
    .padding(.vertical, 6)
    .background(Theme.canvas)
  }

  private func periodList(
    _ rows: [IncomeVsSpendingMaths.PeriodRow],
    allRows: [IncomeVsSpendingMaths.PeriodRow],
    interval: ReportInterval,
    scope: ReportScope,
    barScale: Int
  ) -> some View {
    VStack(spacing: 0) {
      ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
        periodRow(row, allRows: allRows, interval: interval, scope: scope, barScale: barScale)
        if index < rows.count - 1 {
          Divider()
        }
      }
    }
    .cardSurface()
  }

  @ViewBuilder
  private func periodRow(
    _ row: IncomeVsSpendingMaths.PeriodRow,
    allRows: [IncomeVsSpendingMaths.PeriodRow],
    interval: ReportInterval,
    scope: ReportScope,
    barScale: Int
  ) -> some View {
    if row.isEmpty {
      emptyPeriodRow(row, interval: interval)
    } else {
      IncomeVsSpendingPeriodRow(
        row: row,
        interval: interval,
        allRows: allRows,
        barScale: barScale,
        scope: scope,
        currencyFormat: model.currencyFormat
      )
    }
  }

  private func emptyPeriodRow(_ row: IncomeVsSpendingMaths.PeriodRow, interval: ReportInterval) -> some View {
    let title = IncomeVsSpendingMaths.periodTitle(row, interval: interval, today: Date.now.isoDateString)
    let stacks = dynamicTypeSize.isAccessibilitySize
    let layout = stacks
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout())
    return layout {
      Text(title.display)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondary)
      if !stacks { Spacer() }
      Text("No activity")
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(title.spoken), no activity")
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

  private func dimmed<Content: View>(_ content: Content, _ stale: Bool) -> some View {
    content
      .opacity(stale ? 0.55 : 1)
      .disabled(stale)
      .animation(Theme.Motion.standard, value: stale)
  }

  private func fetch() async {
    let token = fetchGate.begin()
    phase = .loading
    let interval = effectiveInterval
    let from = range.fromISO
    let to = range.toISO
    let scope = self.scope
    let key = fetchKey
    do {
      let next = try await model.apiClient.fetchIncomeVsSpending(
        planID: model.settings.planID,
        from: from,
        to: to,
        interval: interval,
        accountIDs: Array(scope.accountIDs),
        categoryIDs: Array(scope.categoryIDs),
        netRefunds: true
      )
      guard fetchGate.mayCommit(token) else { return }
      withAnimation(Theme.Motion.arrive) {
        loaded = Loaded(report: next, interval: interval, from: from, to: to, scope: scope, key: key)
        phase = .loaded
      }
    } catch {
      guard fetchGate.mayCommit(token) else { return }
      // Drop the previous window's figures so they never sit under the new
      // filter chips; the placeholder offers Retry instead. A failed refetch
      // of the same window keeps what is on screen, which is still right.
      withAnimation(Theme.Motion.arrive) {
        if loaded?.key != key {
          loaded = nil
        }
        phase = .failed(error.localizedDescription)
      }
    }
  }
}

struct AgeOfMoneyDetailView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var scope = ReportScope()
  @State private var interval: ReportInterval = .month
  @State private var report: AgeOfMoneyReport?
  @State private var phase: LoadPhase = .idle
  @State private var fetchGate = ReportFetchGate()

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        // No range picker: the server replays income lots from the start of
        // the window, so the age is only honest over the full history.
        ReportFilterBar(interval: $interval, intervalChoices: [.week, .month], scope: $scope)

        if let report {
          let measured = report.periods.filter { $0.ageOfMoneyDays != nil }
          let latest = measured.last?.ageOfMoneyDays
          let previous = measured.dropLast().last?.ageOfMoneyDays
          let matchedTotal = report.periods.map(\.spent).saturatingSum()
          let unmatchedTotal = report.periods.map(\.unmatchedSpending).saturatingSum()

          VStack(spacing: 10) {
            Text("Money Age")
              .font(.subheadline)
              .foregroundStyle(.secondary)
            if let latest {
              let days = Int(latest.rounded())
              Text(ReflectMaths.daysLabel(days, capitalised: true))
                .font(.largeTitle.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Theme.textPrimary)
                .rollingNumber(days)
              if let previous {
                let delta = days - Int(previous.rounded())
                Text("\(delta > 0 ? "+" : "")\(ReflectMaths.daysLabel(delta)) on previous period")
                  .font(.footnote.weight(.medium))
                  .monospacedDigit()
                  .foregroundStyle(delta == 0 ? Color.secondary : Theme.amountColour(delta))
                  .rollingNumber(delta)
              }
            } else {
              Text("Not enough matched income yet")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            if measured.count > 1 {
              Sparkline(
                values: measured.compactMap(\.ageOfMoneyDays),
                voice: .days("Money age", periods: measured.map(\.period)),
                colour: Theme.inflow,
                height: 80
              )
            }
            if matchedTotal > 0 {
              Text("\(MoneyCodec.displayString(for: matchedTotal, currencyFormat: model.currencyFormat)) of spending matched to income")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }
          .frame(maxWidth: .infinity)
          .padding(16)
          .cardSurface()

          if unmatchedTotal > 0 {
            Text("\(MoneyCodec.displayString(for: unmatchedTotal, currencyFormat: model.currencyFormat)) of spending predates the earliest recorded income and is excluded from the weighted age.")
              .font(.footnote)
              .foregroundStyle(.secondary)
              .padding(.horizontal, 4)
          }

          VStack(spacing: 0) {
            ForEach(report.periods.reversed().enumerated(), id: \.element.id) { index, period in
              periodRow(period)
              if index < report.periods.count - 1 {
                Divider().padding(.leading, 16)
              }
            }
          }
          .cardSurface()
        } else {
          PhasePlaceholder(phase: phase) {
            await fetch()
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 24)
    }
    .background(Theme.canvas)
    .navigationTitle("Money Age")
    .navigationBarTitleDisplayMode(.inline)
    .task(id: scope.key + "|" + interval.rawValue) {
      await fetch()
    }
  }

  @ViewBuilder
  private func periodRow(_ period: AgeOfMoneyPeriod) -> some View {
    if period.ageOfMoneyDays == nil, period.spent == 0, period.unmatchedSpending == 0 {
      emptyPeriodRow(period)
    } else {
      filledPeriodRow(period)
    }
  }

  /// A month with no spending gets Income vs Spending's short grey row, so the
  /// months with figures stand out.
  private func emptyPeriodRow(_ period: AgeOfMoneyPeriod) -> some View {
    let label = LedgerDate.periodLabel(period.period)
    let stacks = dynamicTypeSize.isAccessibilitySize
    let layout = stacks
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout())
    return layout {
      Text(label)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondary)
      if !stacks { Spacer() }
      Text("No activity")
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(label), no activity")
  }

  private func filledPeriodRow(_ period: AgeOfMoneyPeriod) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      MoneyRow { _ in
        Text(LedgerDate.periodLabel(period.period))
          .font(.subheadline)
          .foregroundStyle(Theme.textPrimary)
      } figure: { stacks in
        if let age = period.ageOfMoneyDays {
          Text(ReflectMaths.daysLabel(Int(age.rounded())))
            .font(.subheadline.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(Theme.textPrimary)
            .moneyFigure(stacks)
        } else {
          Text("—")
            .foregroundStyle(.secondary)
        }
      }
      HStack(spacing: 12) {
        Text("Matched \(MoneyCodec.displayString(for: period.spent, currencyFormat: model.currencyFormat))")
        if period.unmatchedSpending > 0 {
          Text("Unmatched \(MoneyCodec.displayString(for: period.unmatchedSpending, currencyFormat: model.currencyFormat))")
        }
      }
      .font(.caption)
      .monospacedDigit()
      .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 16)
    .padding(.vertical, 11)
  }

  private func fetch() async {
    let token = fetchGate.begin()
    phase = .loading
    do {
      let next = try await model.apiClient.fetchAgeOfMoney(
        planID: model.settings.planID,
        interval: interval,
        accountIDs: Array(scope.accountIDs)
      )
      guard fetchGate.mayCommit(token) else { return }
      withAnimation(Theme.Motion.arrive) {
        report = next
        phase = .loaded
      }
    } catch {
      guard fetchGate.mayCommit(token) else { return }
      // Drop the previous window's figures so they never sit under the new
      // filter chips; the placeholder offers Retry instead.
      withAnimation(Theme.Motion.arrive) {
        report = nil
        phase = .failed(error.localizedDescription)
      }
    }
  }
}
