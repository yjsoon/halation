import SwiftUI

enum RegisterScope: Hashable {
  case all
  case account(String)
  case unapproved

  var accountID: String? {
    if case .account(let id) = self {
      return id
    }
    return nil
  }
}

/// One value per render: section headers, counts, totals and empty states all use
/// the same filtered rows instead of re-running the ledger search for each one.
struct RegisterSnapshot {
  enum Mode {
    case ledger
    case inbox
  }

  struct DateSection: Identifiable {
    let date: String
    var pending: [PendingRow] = []
    var transactions: [Transaction] = []
    var schedules: [ScheduledTransaction] = []
    var id: String { date }
  }

  let transactionCount: Int
  let scheduleCount: Int
  let isEmpty: Bool
  let inflow: Int
  let outflow: Int
  let currentDateSections: [DateSection]
  let disclosureDateSections: [DateSection]
  let scheduledDisclosureCount: Int

  init(
    transactions: [Transaction],
    pending: [PendingRow],
    schedules: [ScheduledTransaction],
    today: String,
    mode: Mode = .ledger
  ) {
    transactionCount = transactions.count
    scheduleCount = schedules.count
    isEmpty = transactions.isEmpty && pending.isEmpty && schedules.isEmpty
    var current: [String: DateSection] = [:]
    var upcoming: [String: DateSection] = [:]
    var inflow = 0
    var outflow = 0
    var upcomingCount = schedules.count
    for row in transactions {
      if row.amount > 0 { inflow += row.amount }
      if row.amount < 0 { outflow -= row.amount }
      if mode == .ledger, row.date > today {
        upcoming[row.date, default: DateSection(date: row.date)].transactions.append(row)
        upcomingCount += 1
      } else {
        current[row.date, default: DateSection(date: row.date)].transactions.append(row)
      }
    }
    for row in pending {
      if mode == .ledger, row.isoDate > today {
        upcoming[row.isoDate, default: DateSection(date: row.isoDate)].pending.append(row)
        upcomingCount += 1
      } else {
        current[row.isoDate, default: DateSection(date: row.isoDate)].pending.append(row)
      }
    }
    // Recurrences belong in Scheduled even when their next date is overdue.
    for row in schedules {
      upcoming[row.dateNext, default: DateSection(date: row.dateNext)].schedules.append(row)
    }
    self.inflow = inflow
    self.outflow = outflow
    currentDateSections = current.values.sorted { $0.date > $1.date }
    disclosureDateSections = upcoming.values.sorted { $0.date > $1.date }
    scheduledDisclosureCount = upcomingCount
  }
}

/// A walk back through older pages that found nothing this register lists:
/// how many rows it listed throughout, in which ledger load and under which
/// filters.
private struct OlderPageTap: Equatable {
  let listedCount: Int
  let generation: Int
  let filterKey: String
}

private struct RegisterFilterCounts {
  let unapproved: Int
  let uncleared: Int
  let uncategorised: Int
  let toConfirm: Int
  let toClaim: Int
}

private struct RegisterSearchPage: Equatable {
  var query = ""
  var transactions: [Transaction] = []
  var hasMore = false
  var nextOffset: Int?
  var loading = false
  var loadingMore = false
  var error: String?
}

/// iOS 26 draws a pushed search drawer's text a beat before its capsule, so a
/// drawer present on arrival flashes bare text over the register. The drawer
/// is added only when asked for, and pinned while shown so a sheet dismissal
/// cannot retarget it and jump the List. It hangs off a background rather
/// than the List itself: toggling a modifier on the List would rebuild it and
/// lose the scroll position.
private struct RegisterSearchDrawer: ViewModifier {
  @Binding var text: String
  @Binding var isPresented: Bool
  let isShown: Bool
  /// Keeps the navigation bar up while searching, so Select All and Done
  /// stay reachable over the results.
  var keepsToolbar = false

  func body(content: Content) -> some View {
    content.background {
      if isShown {
        Color.clear
          .searchable(text: $text, isPresented: $isPresented, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search transactions or amounts")
          .searchPresentationToolbarBehavior(keepsToolbar ? .avoidHidingContent : .automatic)
      }
    }
  }
}

enum RegisterAmountFilter: Hashable {
  case income
  case spending
}

/// Matches a register row to an Income vs Spending figure: sign, category,
/// payee, and plain-transfer exclusion. Split parents stay whole rows.
/// `refundCategoryIDs`, when set, takes inflows filed under those categories
/// out of income: they are refunds, and a net-of-refunds figure left them out.
enum RegisterReportFilter {
  static func include(
    _ transaction: Transaction,
    categoryID: String? = nil,
    categoryIDs: Set<String>? = nil,
    payeeID: String? = nil,
    payeeName: String? = nil,
    missingPayee: Bool = false,
    dateRange: ClosedRange<String>? = nil,
    accountIDs: Set<String>? = nil,
    amountFilter: RegisterAmountFilter? = nil,
    refundCategoryIDs: Set<String>? = nil,
    excludePlainTransfers: Bool = false
  ) -> Bool {
    if let accountIDs, !accountIDs.isEmpty, !accountIDs.contains(transaction.accountID) {
      return false
    }
    if let dateRange, !dateRange.contains(transaction.date) {
      return false
    }
    if let amountFilter {
      switch amountFilter {
      case .income:
        if matchesIncome(transaction, refundCategoryIDs: refundCategoryIDs) == false { return false }
      case .spending:
        if matchingAmount(transaction, positive: false) == false { return false }
      }
    }
    if excludePlainTransfers, isOnlyPlainTransfer(transaction) {
      return false
    }
    if let categoryID {
      if !matchesCategory(transaction, categoryID: categoryID) {
        return false
      }
    }
    // A report's category scope: any of the chosen categories.
    if let categoryIDs, !categoryIDs.isEmpty,
       !categoryIDs.contains(where: { matchesCategory(transaction, categoryID: $0) }) {
      return false
    }
    // `missingPayee` is the only signal for the report's missing-payee bucket.
    // "No payee" is that bucket's label, not a reserved name, so a real payee
    // called that still matches by id or snapshot name.
    if missingPayee {
      if hasPayee(transaction) { return false }
    } else if let payeeID {
      if !matchesPayeeID(transaction, payeeID) { return false }
    } else if let payeeName, !payeeName.isEmpty {
      if !matchesPayeeName(transaction, payeeName) { return false }
    }
    return true
  }

  private static func matchingAmount(_ transaction: Transaction, positive: Bool) -> Bool {
    if positive {
      return transaction.amount > 0 || transaction.subtransactions.contains { !$0.deleted && $0.amount > 0 }
    }
    return transaction.amount < 0 || transaction.subtransactions.contains { !$0.deleted && $0.amount < 0 }
  }

  /// Income is an inflow. With `refundCategoryIDs`, an inflow whose category
  /// is in that set is a refund and does not count; a split still counts when
  /// any live line is income. The line's category is its own, or the parent's
  /// when the line has none, as the report coalesces it. Nil keeps the sign check.
  private static func matchesIncome(_ transaction: Transaction, refundCategoryIDs: Set<String>?) -> Bool {
    guard let refundCategoryIDs else {
      return matchingAmount(transaction, positive: true)
    }
    let live = transaction.subtransactions.filter { !$0.deleted }
    if live.isEmpty {
      return transaction.amount > 0 && !isRefund(transaction.categoryID, refundCategoryIDs)
    }
    return live.contains { line in
      line.amount > 0 && !isRefund(line.categoryID ?? transaction.categoryID, refundCategoryIDs)
    }
  }

  private static func isRefund(_ categoryID: String?, _ refundCategoryIDs: Set<String>) -> Bool {
    guard let categoryID, !categoryID.isEmpty else { return false }
    return refundCategoryIDs.contains(categoryID)
  }

  private static func isPlainTransfer(categoryID: String?, transferAccountID: String?, transferTransactionID: String?) -> Bool {
    categoryID == nil && (transferAccountID != nil || transferTransactionID != nil)
  }

  private static func isOnlyPlainTransfer(_ transaction: Transaction) -> Bool {
    let live = transaction.subtransactions.filter { !$0.deleted }
    if live.isEmpty {
      return isPlainTransfer(
        categoryID: transaction.categoryID,
        transferAccountID: transaction.transferAccountID,
        transferTransactionID: transaction.transferTransactionID
      )
    }
    return live.allSatisfy {
      isPlainTransfer(
        categoryID: $0.categoryID ?? transaction.categoryID,
        transferAccountID: $0.transferAccountID ?? transaction.transferAccountID,
        transferTransactionID: $0.transferTransactionID ?? transaction.transferTransactionID
      )
    }
  }

  private static func matchesCategory(_ transaction: Transaction, categoryID: String) -> Bool {
    if categoryID == CategoryGroup.uncategorisedCategoryID {
      let live = transaction.subtransactions.filter { !$0.deleted }
      if live.isEmpty {
        return transaction.categoryID == nil
      }
      // The report coalesces a split line's category to the parent's, so an
      // uncategorised line only exists when the parent has no category either.
      return live.contains { ($0.categoryID ?? transaction.categoryID) == nil }
    }
    return transaction.categoryID == categoryID
      || transaction.subtransactions.contains { !$0.deleted && $0.categoryID == categoryID }
  }

  private static func hasPayee(_ transaction: Transaction) -> Bool {
    if let payeeID = transaction.payeeID, !payeeID.isEmpty { return true }
    if let name = transaction.payeeName, !name.isEmpty { return true }
    return transaction.subtransactions.contains {
      !$0.deleted && (($0.payeeID?.isEmpty == false) || ($0.payeeName?.isEmpty == false))
    }
  }

  private static func matchesPayeeID(_ transaction: Transaction, _ payeeID: String) -> Bool {
    transaction.payeeID == payeeID
      || transaction.subtransactions.contains { !$0.deleted && $0.payeeID == payeeID }
  }

  private static func matchesPayeeName(_ transaction: Transaction, _ payeeName: String) -> Bool {
    transaction.payeeName == payeeName
      || transaction.importPayeeName == payeeName
      || transaction.subtransactions.contains { !$0.deleted && $0.payeeName == payeeName }
  }
}

struct RegisterView: View {
  @Environment(AppModel.self) private var model
  let scope: RegisterScope
  var categoryID: String?
  /// A report's category scope, narrowing on top of `categoryID`.
  var categoryIDs: Set<String>?
  var payeeID: String?
  var payeeName: String?
  var missingPayee = false
  var dateRange: ClosedRange<String>?
  var accountIDs: Set<String>?
  var amountFilter: RegisterAmountFilter?
  /// Spending categories. An inflow filed under one is a refund, not income.
  /// Nil leaves income as a sign check.
  var refundCategoryIDs: Set<String>?
  var excludePlainTransfers = false
  /// A caller's own screen title, for a drill-down the filters cannot name
  /// (a single day from a report).
  var titleOverride: String?

  @State private var searchText = ""
  /// The search drawer exists only once the magnifier asks for it; see
  /// `RegisterSearchDrawer`.
  @State private var showsSearch = false
  @State private var isSearchPresented = false
  /// This register's place in `RootChromeState`'s ⌘F list while on screen.
  @State private var searchKeyID = UUID()
  @State private var searchPage = RegisterSearchPage()
  @State private var unclearedOnly = false
  @State private var uncategorisedOnly = false
  @State private var toConfirmOnly = false
  @State private var toClaimOnly = false
  @State private var unapprovedOnly = false
  /// The row that last started an older page ahead of the reader.
  @State private var olderPagePrefetchedRowID: String?
  /// The last older-page walk that listed nothing here. A view that filters
  /// plan-wide pages can go a long way without a row; this stops the footer
  /// walking further until the reader asks.
  @State private var olderPageTap: OlderPageTap?
  /// The next walk was asked for by a tap, so VoiceOver hears how it ended.
  @State private var olderWalkAnnounces = false

  @State private var editingTransaction: Transaction?
  @State private var isShowingReconciliation = false
  @State private var editingAccount: Account?
  @State private var membershipsAccount: Account?
  @State private var statusError: String?
  @State private var transactionPendingDeletion: Transaction?
  @State private var deleteError: String?
  @State private var pendingRowAction: PendingRow?
  @SceneStorage("howmuch.register.scheduledExpanded") private var expandedScheduleAccountIDs = ""
  /// Draws the register with UIKit rows (`RegisterCollectionList`). Settings
  /// can turn it off.
  @AppStorage(RegisterCollectionList.switchKey) private var uikitListSwitch = RegisterCollectionList.isOnByDefault
  @State private var editingSchedule: ScheduledTransaction?
  /// Rows picked to add up, by id; nil outside selection mode. Rows are kept
  /// so a pick survives a search or filter that hides it.
  @State private var selection: [String: Transaction]?
  @State private var isPickingBulkCategory = false
  @State private var mastheadMetrics = RegisterMastheadMetrics()
  @Environment(\.dynamicTypeSize) private var mastheadTypeSize
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @State private var isNarrow = false
  @Environment(RootChromeState.self) private var chrome: RootChromeState?

  init(
    scope: RegisterScope,
    categoryID: String? = nil,
    categoryIDs: Set<String>? = nil,
    payeeID: String? = nil,
    payeeName: String? = nil,
    missingPayee: Bool = false,
    dateRange: ClosedRange<String>? = nil,
    accountIDs: Set<String>? = nil,
    amountFilter: RegisterAmountFilter? = nil,
    refundCategoryIDs: Set<String>? = nil,
    excludePlainTransfers: Bool = false,
    title: String? = nil
  ) {
    self.scope = scope
    self.categoryID = categoryID
    self.categoryIDs = categoryIDs
    self.payeeID = payeeID
    self.payeeName = payeeName
    self.missingPayee = missingPayee
    self.dateRange = dateRange
    self.accountIDs = accountIDs
    self.amountFilter = amountFilter
    self.refundCategoryIDs = refundCategoryIDs
    self.excludePlainTransfers = excludePlainTransfers
    titleOverride = title
  }

  var body: some View {
    // Everything below derives from these once per render. `model.transactions`
    // is an overlay computed on each read, and the counts feed several menu
    // items and titles, so reading them lazily repeated whole-ledger passes.
    let ledger = model.transactions
    let scopedLedger = scoped(ledger)
    let approvalScoped = needsApprovalRows ? scoped(model.unapprovedTransactions) : []
    let counts = filterCounts(scopedLedger: scopedLedger, approvalScoped: approvalScoped)
    let transactions = visibleTransactions(scopedLedger: scopedLedger, approvalScoped: approvalScoped)
    let snapshot = RegisterSnapshot(
      transactions: transactions,
      pending: visiblePendingRows,
      schedules: visibleSchedules,
      today: Date.now.isoDateString,
      mode: showingUnapprovedQueue ? .inbox : .ledger
    )
    let prefetchRowID = olderPagePrefetchRowID(snapshot)
    let masthead = scopedAccount.flatMap { mastheadScene(account: $0, rewards: model.registerRewards(forAccount: $0.id)) }
    Group {
      if usesUIKitList {
        RegisterCollectionList(
          model: uikitListModel(snapshot, ledger: ledger, prefetchRowID: prefetchRowID),
          actions: uikitListActions(prefetchRowID: prefetchRowID, tracksSky: masthead != nil),
          bar: usesUIKitBar ? uikitBar(counts) : nil
        )
      } else {
    List {
      workingBalanceSection(ledger: ledger)
      loadingOrFilterSections(snapshot, ledgerIsEmpty: ledger.isEmpty)
      scheduledDisclosureSection(snapshot)
      // The dated rows read as one card: the first header rounds its top
      // corners and the last row its bottom ones.
      ForEach(snapshot.currentDateSections) { section in
        dateSection(
          section,
          prefetchRowID: prefetchRowID,
          isFirst: section.id == snapshot.currentDateSections.first?.id,
          isLast: section.id == snapshot.currentDateSections.last?.id
        )
      }
      searchCoverageSection(snapshot)
      emptyRegisterSection(snapshot)
      olderTransactionsErrorSection
      loadOlderTransactionsSection(snapshot)
    }
    .listStyle(.plain)
    .listSectionSpacing(0)
    .listSectionMargins(.vertical, 0)
    .environment(\.defaultMinListHeaderHeight, 0)
    .scrollContentBackground(.hidden)
    // The card's inset is the List's, so a swiped row is clipped at the card
    // edge and its actions open inside it. It also keeps the List off the
    // column's edges: a List touching the iPad sidebar is stretched under it,
    // and the sidebar's width as safe area widened every swipe-action pane
    // (a 70pt Approve opened 420pt).
    // On iPhone the List draws a swiped row past its own edge without this.
    .scrollClipDisabled(false)
    .onScrollGeometryChange(for: CGPoint.self) { geometry in
      CGPoint(x: geometry.contentInsets.top, y: geometry.contentOffset.y + geometry.contentInsets.top)
    } action: { [mastheadMetrics] _, value in
      mastheadMetrics.topInset = value.x
      mastheadMetrics.offset = value.y
    }
      }
    }
    .padding(.horizontal, RegisterCard.inset)
    // After the inset, so the sunrise runs edge to edge behind the inset rows.
    .background {
      if let masthead {
        RegisterMastheadSky(
          metrics: mastheadMetrics, exposure: masthead.exposure,
          key: "\(model.settings.planID)|masthead|\(masthead.projection.cardID)")
          // Continues the scene under the iPhone Duo's bar column without
          // widening it. Before the safe-area change: after it, the copy made
          // for the top edge lay over the sky.
          .backgroundExtensionEffect()
          .ignoresSafeArea(edges: .top)
      }
    }
    .background(Theme.canvas)
    // While selecting, Select All and Done take the bar and the card says
    // what is going on; a title between them got clipped.
    .navigationTitle(selection == nil ? title : "")
    .navigationBarTitleDisplayMode(.inline)
    .onGeometryChange(for: Bool.self) { $0.size.width < 380 } action: { isNarrow = $0 }
    .toolbar {
      if selection == nil, !usesUIKitBar, let account = scopedAccount {
        ToolbarItem(placement: .principal) {
          Button {
            editingAccount = account
          } label: {
            HStack(spacing: 6) {
              // A narrow window (iPhone SE, iPad beside another app) gives the name the icon's room,
              // for every account, so titles do not differ by name length.
              if !isNarrow {
                Text(account.displayIcon)
              }
              Text(account.name)
                .font(.headline)
                .lineLimit(1)
              Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.textPrimary)
          }
          // The bar's own button style keeps the label at its full width, so a long name ran under
          // Back and Search; plain lets the bar squeeze it and the name truncate.
          .buttonStyle(.plain)
          .accessibilityLabel("\(account.displayIcon) \(account.name)")
          .accessibilityHint("Opens the account editor")
        }
      }
      // Approve All acts on every row, not the picks, so it waits until Done.
      if selection == nil, showingUnapprovedQueue, let approveAllTitle = model.approveAllTitle(for: transactions) {
        ToolbarItem(placement: .topBarTrailing) {
          Button(approveAllTitle) {
            withAnimation(Theme.Motion.standard) {
              model.approveEligible(from: transactions)
            }
          }
          .disabled(model.isApprovalInFlight)
        }
      }
      if !showsSearch, !usesUIKitBar {
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            showsSearch = true
            isSearchPresented = true
          } label: {
            Image(systemName: "magnifyingglass")
          }
          .accessibilityLabel("Search")
          .accessibilityHint("Search transactions or amounts.")
        }
      }
      if let selection {
        ToolbarItem(placement: .topBarLeading) {
          selectAllButton(selection, listed: selectableRows(snapshot))
        }
      }
      if !usesUIKitBar {
      ToolbarItemGroup(placement: .topBarTrailing) {
        // A wide bar has room to show Select; on iPhone it sits first in the
        // menu, and a long press on any row starts it too.
        if selection == nil, horizontalSizeClass == .regular {
          Button("Select") { startSelecting() }
            .accessibilityHint("Pick transactions to add up.")
        }
        if selection != nil {
          Button("Done") {
            withAnimation(Theme.Motion.standard) { selection = nil }
          }
          .accessibilityHint("Stops selecting transactions.")
        } else {
          registerOverflowMenu(counts)
        }
      }
      }
    }
    // Select All takes the back button's place; Done is the way out.
    .navigationBarBackButtonHidden(selection != nil)
    // The total takes the tab row's place while selecting: the tab bar, Add
    // and Assistant step aside (see `RootChromeState`), so the bar has the
    // full width at the bottom, where a thumb picks rows.
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if let selection {
        selectionBar(selection, ledger: showingUnapprovedQueue ? approvalScoped : ledger, visible: transactions)
          .transition(.move(edge: .bottom).combined(with: .opacity))
      }
    }
    .onChange(of: selection != nil) { _, selecting in
      chrome?.isSelectingTransactions = selecting
    }
    .onAppear {
      if selection != nil { chrome?.isSelectingTransactions = true }
    }
    .onDisappear {
      chrome?.isSelectingTransactions = false
    }
    .modifier(RegisterSearchDrawer(text: $searchText, isPresented: $isSearchPresented, isShown: showsSearch, keepsToolbar: selection != nil))
    .onChange(of: isSearchPresented) { _, presented in
      if !presented, searchText.isEmpty {
        showsSearch = false
      }
    }
    .task(id: searchFetchKey) {
      await runRegisterSearch()
    }
    .refreshable {
      await model.refresh(slices: TabRefresh.register, quiet: false)
    }
    .sheet(isPresented: $isPickingBulkCategory) {
      bulkCategorySheet
    }
    .sheet(isPresented: $isShowingReconciliation) {
      AccountReconciliationSheet(preferredAccountID: scope.accountID)
        .blocksCapturePresentation()
    }
    .sheet(item: $editingAccount) { account in
      EditAccountSheet(account: account)
        .blocksCapturePresentation()
    }
    .sheet(item: $membershipsAccount) { account in
      AccountMembershipSheet(accountID: account.id)
        .blocksCapturePresentation()
    }
    .sheet(item: $editingTransaction) { transaction in
      TransactionEditorSheet(transaction: transaction)
        .blocksCapturePresentation()
    }
    .sheet(item: $editingSchedule) { schedule in
      ScheduledTransactionEditorView(schedule: schedule)
        .blocksCapturePresentation()
    }
    .alert("Couldn’t update status", isPresented: Binding(
      get: { statusError != nil },
      set: { if !$0 { statusError = nil } }
    )) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(statusError ?? "Refresh and try again.")
    }
    .binaryConfirm(
      "Delete this transaction?",
      presenting: $transactionPendingDeletion,
      confirm: .destructive("Delete Transaction"),
      message: { transaction in
        if let detail = transaction.deleteConfirmationDetail(
          linkedReconciled: model.hasReconciledLinkedTransfer(ids: transaction.linkedTransferIDs)
        ) {
          Text(detail)
        }
      }
    ) { transaction in
      delete(transaction)
    }
    .alert("Couldn’t delete transaction", isPresented: Binding(
      get: { deleteError != nil },
      set: { if !$0 { deleteError = nil } }
    )) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(deleteError ?? "Please try again.")
    }
    .confirmationDialog(
      "This transaction hasn’t reached the server.",
      isPresented: Binding(
        get: { pendingRowAction != nil },
        set: { if !$0 { pendingRowAction = nil } }
      ),
      titleVisibility: .visible,
      presenting: pendingRowAction
    ) { row in
      Button("Retry") {
        model.retryPending(row.id)
      }
      Button("Discard Transaction", role: .destructive) {
        model.discardPending(row.id)
      }
    }
    .task {
      switch model.scheduledTransactionsPhase {
      case .idle, .failed:
        await model.refreshScheduledTransactions()
      case .loading, .loaded:
        break
      }
    }
    // The "New" count for exactly this register's scope. Only a narrowed
    // register needs its own request: the plan-wide count is already fetched
    // with the ledger, and asking again here would double every refresh.
    .task(id: unapprovedCountScopeKey) {
      if let accountID = countableAccountID, !loadsQueueEagerly {
        await model.refreshUnapprovedCount(forAccountID: accountID)
      }
    }
    // The rows behind the "New" badge, fetched here rather than at launch, and
    // released again once no register is showing them. `queueViewerID` keeps
    // one pane's close from pulling the rows out from under a sibling on iPad.
    .task(id: showingUnapprovedQueue || loadsQueueEagerly) {
      if showingUnapprovedQueue || loadsQueueEagerly {
        await model.openUnapprovedQueue(viewer: queueViewerID)
      } else {
        model.closeUnapprovedQueue(viewer: queueViewerID)
      }
    }
    .onAppear {
      chrome?.beginRegisterSearch(id: searchKeyID) {
        showsSearch = true
        isSearchPresented = true
      }
      if let accountID = scope.accountID {
        model.beginFocusedRegisterAccount(accountID)
      }
    }
    // A scope change rebuilds this view in place, so `onDisappear` never fires
    // for the identity it used to have. Release that one explicitly.
    .onChange(of: queueViewerID) { previous, _ in
      model.closeUnapprovedQueue(viewer: previous)
    }
    .onDisappear {
      chrome?.endRegisterSearch(id: searchKeyID)
      if let accountID = scope.accountID {
        model.endFocusedRegisterAccount(accountID)
      }
      model.closeUnapprovedQueue(viewer: queueViewerID)
    }
  }

  @ViewBuilder
  private func registerOverflowMenu(_ counts: RegisterFilterCounts) -> some View {
    if let account = scopedAccount {
      Menu {
        selectMenuButton
        Divider()
        Button {
          editingAccount = account
        } label: {
          Label("Edit Account", systemImage: "pencil")
        }
        if !account.closed {
          Button {
            model.toggleAccountFavourite(account.id)
          } label: {
            Label(
              model.isAccountFavourite(account.id) ? "Remove from Favourites" : "Add to Favourites",
              systemImage: model.isAccountFavourite(account.id) ? "star.slash" : "star"
            )
          }
        }
        Button {
          membershipsAccount = account
        } label: {
          Label("Groups…", systemImage: "folder")
        }
        if showsRegisterFilterMenu(counts) {
          Divider()
          registerFilterMenuItems(counts)
        }
        Divider()
        reconcileMenuButton
      } label: {
        Image(systemName: "ellipsis.circle")
      }
      .accessibilityLabel("Actions for \(account.name)")
      .accessibilityHint(accountOverflowHint(account, counts: counts))
    } else if scope != .unapproved, !model.accounts.isEmpty {
      Menu {
        selectMenuButton
        if showsRegisterFilterMenu(counts) {
          Divider()
          registerFilterMenuItems(counts)
        }
        Divider()
        Button {
          isShowingReconciliation = true
        } label: {
          Label("Reconcile", systemImage: "checkmark.circle")
        }
        .accessibilityHint("Choose an account, statement date, and statement balance before confirming a reconciliation.")
      } label: {
        Image(systemName: "ellipsis.circle")
      }
      .accessibilityLabel("Register actions")
      .accessibilityHint(showsRegisterFilterMenu(counts) ? "Filters, select, and reconcile." : "Select and reconcile.")
    } else {
      Menu {
        selectMenuButton
        if showsRegisterFilterMenu(counts) {
          Divider()
          registerFilterMenuItems(counts)
        }
      } label: {
        Image(systemName: "ellipsis.circle")
      }
      .accessibilityLabel("Register actions")
      .accessibilityHint(showsRegisterFilterMenu(counts) ? "Filters and select." : "Select transactions.")
    }
  }

  private var selectMenuButton: some View {
    Button {
      startSelecting()
    } label: {
      Label("Select Transactions", systemImage: "checklist")
    }
    .accessibilityHint("Pick transactions to add up.")
  }

  /// The rows a reader can see and tick: today and back, plus the scheduled
  /// ones only while that disclosure is open.
  private func selectableRows(_ snapshot: RegisterSnapshot) -> [Transaction] {
    let sections = snapshot.currentDateSections + (isScheduledExpanded ? snapshot.disclosureDateSections : [])
    return sections.flatMap(\.transactions)
  }

  /// Picks every listed row, or unpicks them once all are picked. Picks
  /// hidden by a search or filter are left alone either way.
  private func selectAllButton(_ selection: [String: Transaction], listed: [Transaction]) -> some View {
    let allPicked = !listed.isEmpty && listed.allSatisfy { selection[$0.id] != nil }
    return Button(allPicked ? "Deselect All" : "Select All") {
      withAnimation(Theme.Motion.standard) {
        for row in listed {
          if allPicked {
            self.selection?.removeValue(forKey: row.id)
          } else {
            self.selection?[row.id] = row
          }
        }
      }
    }
    .disabled(listed.isEmpty)
  }

  /// Enters selection mode, with `first` already picked when a row's long
  /// press started it.
  private func startSelecting(with first: Transaction? = nil) {
    withAnimation(Theme.Motion.standard) {
      selection = first.map { [$0.id: $0] } ?? [:]
    }
  }

  private func toggleSelection(_ transaction: Transaction) {
    if selection?.removeValue(forKey: transaction.id) == nil {
      selection?[transaction.id] = transaction
    }
  }

  /// The picked rows' count and total. A row still listed is read fresh, so a
  /// sync that changes its amount changes the sum too.
  private func selectionBar(_ selection: [String: Transaction], ledger: [Transaction], visible: [Transaction]) -> some View {
    // Freshest amount first: the listed row, then the loaded ledger (a pick
    // hidden by search), then the row as it was when picked.
    var current = Dictionary(ledger.map { ($0.id, $0.amount) }, uniquingKeysWith: { first, _ in first })
    for row in visible { current[row.id] = row.amount }
    let amounts = selection.map { id, row in current[id] ?? row.amount }
    let total = amounts.reduce(0, +)
    let inflow = amounts.filter { $0 > 0 }.reduce(0, +)
    let outflow = -amounts.filter { $0 < 0 }.reduce(0, +)
    let count = selection.count
    // At accessibility sizes Edit and Clear selection take their own line, so
    // the count keeps the bar's width, and the hint stops at two lines rather
    // than cover a third of the rows.
    let stacksActions = mastheadTypeSize.isAccessibilitySize
    let countText = Text(count == 0 ? "Tap transactions to add them up" : "\(count) selected")
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(Theme.textPrimary)
      .lineLimit(stacksActions && count == 0 ? 2 : nil)
      .minimumScaleFactor(stacksActions && count == 0 ? 0.5 : 1)
    let actions = Group {
      bulkEditMenu(Array(selection.values))
      Button {
        withAnimation(Theme.Motion.standard) { self.selection = [:] }
      } label: {
        Image(systemName: "xmark.circle.fill")
          .font(.title3)
          .foregroundStyle(.tertiary)
          .frame(width: 44, height: 44)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Clear selection")
    }
    let totalText = Text(MoneyCodec.signedDisplayString(for: total, currencyFormat: model.currencyFormat))
      .font(.title3.weight(.bold))
      .monospacedDigit()
      .foregroundStyle(Theme.amountColour(total))
      .rollingNumber(total)
    return VStack(alignment: .leading, spacing: 2) {
      HStack(alignment: .center, spacing: 8) {
        // Side by side when it fits; at large text sizes the total goes under
        // the count rather than pushing the card off screen.
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 12) {
            countText
            Spacer(minLength: 8)
            if count > 0 {
              totalText.fixedSize()
            }
          }
          VStack(alignment: .leading, spacing: 2) {
            countText
            if count > 0 {
              totalText
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            }
          }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
        if count > 0, !stacksActions {
          actions
        }
      }
      if count > 0, stacksActions {
        HStack(spacing: 8) {
          actions
        }
      }
      // Its own line: beside the total there is no room for both amounts.
      // Worded as the web register's selected total.
      if inflow > 0, outflow > 0 {
        Text("\(MoneyCodec.displayString(for: inflow, currencyFormat: model.currencyFormat)) in · \(MoneyCodec.displayString(for: outflow, currencyFormat: model.currencyFormat)) out")
          .font(.caption)
          .monospacedDigit()
          .foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 8)
    .padding(.leading, 20)
    .padding(.trailing, count > 0 ? 8 : 20)
    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    // A phone-wide bar reads as the tab row it replaces; on iPad it stays a
    // comfortable reading width under the register.
    .frame(maxWidth: 560)
    .padding(.horizontal, RegisterCard.inset)
    .padding(.bottom, 4)
    .accessibilityElement(children: .contain)
  }

  /// What the picks can change in one go. Each change keeps the picks, so a
  /// category and then a flag can go on the same rows.
  private func bulkEditMenu(_ picked: [Transaction]) -> some View {
    Menu {
      Button {
        isPickingBulkCategory = true
      } label: {
        Label("Category…", systemImage: "tray.full")
      }
      // Transfers and splits carry their category elsewhere.
      .disabled(!picked.contains { $0.transferAccountID == nil && $0.parentTransactionID == nil && !$0.isSplit })
      Menu {
        ForEach(FlagColour.allCases.filter { $0 != .none }) { colour in
          Button {
            bulkEdit { try model.setFlag(colour, on: picked) }
          } label: {
            Label {
              Text(colour.title)
            } icon: {
              // A menu tints SwiftUI symbols with the accent; an original-mode
              // image keeps each flag's own colour.
              Image(uiImage: UIImage(systemName: "flag.fill")!.withTintColor(
                UIColor(Theme.flagColour(named: colour.rawValue) ?? .secondary),
                renderingMode: .alwaysOriginal
              ))
            }
          }
        }
        Divider()
        Button {
          bulkEdit { try model.setFlag(.none, on: picked) }
        } label: {
          Label("Remove Flag", systemImage: "flag.slash")
        }
      } label: {
        Label("Flag", systemImage: "flag")
      }
      // Reconciled rows keep their status: only Reconcile, which checks the
      // statement balance, locks or unlocks a row.
      Section {
        Button {
          bulkEdit { try model.setCleared(true, on: picked) }
        } label: {
          Label("Mark Cleared", systemImage: "c.circle.fill")
        }
        Button {
          bulkEdit { try model.setCleared(false, on: picked) }
        } label: {
          Label("Mark Uncleared", systemImage: "c.circle")
        }
      } header: {
        if picked.contains(where: { $0.cleared == .reconciled }) {
          Text("Reconciled transactions stay locked")
        }
      }
      .disabled(picked.allSatisfy { $0.cleared == .reconciled })
    } label: {
      Text("Edit")
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(minHeight: 36)
    }
    .buttonStyle(.glassProminent)
    .tint(Theme.accent)
    .accessibilityHint("Change the category, flag or cleared status of the selected transactions.")
  }

  /// The category sheet for the picks: ticks their category when they share
  /// one, and none when they differ.
  private var bulkCategorySheet: some View {
    let picked = Array((selection ?? [:]).values)
    let categories = Set(picked.filter { $0.transferAccountID == nil && $0.parentTransactionID == nil && !$0.isSplit }.map(\.categoryID))
    // No category has an empty id, so a mixed selection ticks nothing.
    let shared = categories.count == 1 ? categories.first! : ""
    return NavigationStack {
      CategoryPicker(selectedCategoryID: shared) { category in
        bulkEdit { try model.setCategory(category, on: picked) }
      }
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { isPickingBulkCategory = false }
        }
      }
    }
    .blocksCapturePresentation()
  }

  private func bulkEdit(_ change: () throws -> Void) {
    do {
      try change()
    } catch {
      model.showSaveMessage("Couldn’t change these transactions. \(error.localizedDescription)", kind: .failure)
    }
  }

  private var reconcileMenuButton: some View {
    Button {
      isShowingReconciliation = true
    } label: {
      Label("Reconcile", systemImage: "checkmark.circle")
    }
    .accessibilityHint("Enter a statement date and statement balance before confirming a reconciliation.")
  }

  @ViewBuilder
  private func registerFilterMenuItems(_ counts: RegisterFilterCounts) -> some View {
    if scope != .unapproved, (counts.unapproved > 0 || unapprovedOnly) {
      Toggle(isOn: $unapprovedOnly.animation(Theme.Motion.standard)) {
        Label(reviewNewMenuTitle(counts.unapproved), systemImage: "tray")
      }
      .menuActionDismissBehavior(.disabled)
    }
    if counts.uncleared > 0 || unclearedOnly {
      Toggle(isOn: $unclearedOnly.animation(Theme.Motion.standard)) {
        Label(unclearedMenuTitle(counts.uncleared), systemImage: "circle")
      }
      .menuActionDismissBehavior(.disabled)
    }
    if counts.uncategorised > 0 || uncategorisedOnly {
      Toggle(isOn: $uncategorisedOnly.animation(Theme.Motion.standard)) {
        Label(uncategorisedMenuTitle(counts.uncategorised), systemImage: "tag.slash")
      }
      .menuActionDismissBehavior(.disabled)
    }
    if counts.toConfirm > 0 || toConfirmOnly {
      Toggle(isOn: $toConfirmOnly.animation(Theme.Motion.standard)) {
        Label(toConfirmMenuTitle(counts.toConfirm), systemImage: "circle.dashed")
      }
      .menuActionDismissBehavior(.disabled)
    }
    if counts.toClaim > 0 || toClaimOnly {
      Toggle(isOn: $toClaimOnly.animation(Theme.Motion.standard)) {
        Label(toClaimMenuTitle(counts.toClaim), systemImage: "doc.text")
      }
      .menuActionDismissBehavior(.disabled)
    }
  }

  private func accountOverflowHint(_ account: Account, counts: RegisterFilterCounts) -> String {
    var parts = ["Edit Account"]
    if !account.closed {
      parts.append("favourites")
    }
    if showsRegisterFilterMenu(counts) {
      parts.append("filters")
    }
    parts.append("groups")
    parts.append("select")
    parts.append("reconcile")
    let head = parts.dropLast().joined(separator: ", ")
    return "\(head), and \(parts.last ?? "reconcile")."
  }

  @ViewBuilder
  private func workingBalanceSection(ledger: [Transaction]) -> some View {
    if let account = scopedAccount {
      let working = account.balance
      let current = currentBalance(for: account, ledger: ledger)
      let reconciledSubtitle = lastReconciledSubtitle(ledger: ledger)
      // Reward minimum/cap for this account's card, in view while adding.
      let rewards = model.registerRewards(forAccount: account.id)
      Section {
        if let masthead = mastheadScene(account: account, rewards: rewards) {
          mastheadRow(
            masthead, account: account, rewards: rewards, current: current, working: working,
            reconciledSubtitle: reconciledSubtitle, ledger: ledger)
        } else {
          VStack(alignment: .leading, spacing: 2) {
            Text(MoneyCodec.displayString(for: current, currencyFormat: model.currencyFormat))
              .font(.title2.weight(.bold))
              .monospacedDigit()
              // One line, so the minus never takes a line of its own.
              .lineLimit(1)
              .minimumScaleFactor(0.5)
              .rollingNumber(current)
              .foregroundStyle(Theme.textPrimary)
              .accessibilityLabel(headlineAccessibilityLabel(current: current, working: working))
            if current != working {
              Text("Working \(MoneyCodec.displayString(for: working, currencyFormat: model.currencyFormat).replacingOccurrences(of: "-", with: "-\u{2060}")) including posted scheduled")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
            Button {
              isShowingReconciliation = true
            } label: {
              Text(reconciledSubtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reconciledSubtitle)
            .accessibilityHint("Opens reconcile.")
          }
          .padding(.vertical, 8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
          .loadsRegisterRewards(accountID: account.id)
          ForEach(rewards.rows) { row in
            RegisterRewardRow(accountID: account.id, row: row, asOf: rewards.asOf)
              .padding(.bottom, 8)
              .listRowInsets(EdgeInsets())
              .listRowBackground(Color.clear)
              .listRowSeparator(.hidden)
          }
        }
      }
    }
  }

  // MARK: Sunrise masthead

  private struct MastheadScene {
    let exposure: RewardExposure
    let projection: RewardRowProjection
  }

  /// The account's reward card, when it has a picture. One card only: two cards' words on one ground would
  /// read as one scene for both. Accessibility sizes keep the paper row with its scene band, and selecting
  /// keeps the plain header under the selection bar.
  private func mastheadScene(account: Account, rewards: RegisterRewards) -> MastheadScene? {
    guard selection == nil, !mastheadTypeSize.isAccessibilitySize, rewards.rows.count == 1,
      let row = rewards.rows.first
    else { return nil }
    let projection = RewardRowProjection.make(row: row, asOf: rewards.asOf, isRange: false)
    guard let exposure = RewardExposure(projection) else { return nil }
    return MastheadScene(exposure: exposure, projection: projection)
  }

  /// The whole header as one row on the sunrise that `RegisterMastheadSky` draws behind the list: the
  /// balance in the sky, with the reconcile date under it, and the reward card's words on the ground.
  /// The title above already names the card, so the words carry no name unless the card's differs.
  private func mastheadRow(
    _ masthead: MastheadScene, account: Account, rewards: RegisterRewards, current: Int, working: Int,
    reconciledSubtitle: String, ledger: [Transaction]
  ) -> some View {
    let ink = masthead.projection.rewardType == .miles ? Theme.Face.inkMiles : Theme.Face.inkCashback
    let softInk = ink.opacity(0.78)
    let metrics = mastheadMetrics
    let barBottom = mastheadMetrics.topInset
    let balance = Text(MoneyCodec.displayString(for: current, currencyFormat: model.currencyFormat))
      .font(.title2.weight(.bold))
      .monospacedDigit()
      .accessibilityLabel(headlineAccessibilityLabel(current: current, working: working))
    let reconcile = Button {
      isShowingReconciliation = true
    } label: {
      Text(mastheadReconciled(ledger: ledger))
        .font(.footnote)
        .foregroundStyle(softInk)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(reconciledSubtitle)
    .accessibilityHint("Opens reconcile.")
    return VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        // The caption sits under the balance, clear of the sun at the trailing end of the sky.
        VStack(alignment: .leading, spacing: 0) {
          balance
          reconcile
        }
        .rollingNumber(current)
        .foregroundStyle(ink)
        .accessibilityElement(children: .contain)
        if current != working {
          Text("Working \(MoneyCodec.displayString(for: working, currencyFormat: model.currencyFormat).replacingOccurrences(of: "-", with: "-\u{2060}")) including posted scheduled")
            .font(.caption)
            .foregroundStyle(softInk)
            .accessibilityHidden(true)
        }
      }
      .mastheadFadesUnderBar(barBottom)
      .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("masthead")).maxY } action: {
        metrics.skyWordsBottom = $0
      }
      RegisterRewardRow(
        accountID: account.id, row: rewards.rows[0], asOf: rewards.asOf, placement: .masthead,
        mastheadName: masthead.projection.title != account.name)
        .mastheadFadesUnderBar(barBottom)
        .padding(.top, RegisterMasthead.band)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("masthead")).minY } action: {
          metrics.groundWordsTop = $0
        }
    }
    .padding(.top, 4)
    .padding(.bottom, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .coordinateSpace(.named("masthead"))
    // Not reset when the row disappears: the list unloads it once it scrolls far off, and on its way back its
    // height has not changed, so this never reports again and the sky would stay hidden.
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { metrics.rowHeight = $0 }
    .listRowInsets(EdgeInsets())
    .listRowBackground(Color.clear)
    .listRowSeparator(.hidden)
    .loadsRegisterRewards(accountID: account.id)
  }

  /// The reconcile date as a caption under the balance: "Reconciled Thu 11 Sep 2025".
  private func mastheadReconciled(ledger: [Transaction]) -> String {
    if let date = lastReconciledISODate(ledger: ledger) {
      return "Reconciled \(LedgerDate.friendlyString(fromISO: date))"
    }
    if model.ledgerPhase != .loaded || model.isFillingHorizon {
      return "Reconciled …"
    }
    return "Not reconciled"
  }

  @ViewBuilder
  private func loadingOrFilterSections(_ snapshot: RegisterSnapshot, ledgerIsEmpty: Bool) -> some View {
    if ledgerIsEmpty, model.ledgerPhase != .loaded {
      Section {
        PhasePlaceholder(phase: model.ledgerPhase) {
          await model.refreshLedger()
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
      }
    } else {
      if scope != .unapproved, let summary = activeRegisterFilterSummary {
        Section {
          HStack(spacing: 8) {
            Text(summary)
              .font(.subheadline)
              .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 8)
            Button("Clear") {
              withAnimation(Theme.Motion.standard) {
                clearRegisterFilters()
              }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel("Clear filters")
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 8)
          .listRowInsets(EdgeInsets())
          .listRowBackground(Theme.surfaceMuted)
          .listRowSeparator(.hidden)
        }
      }
      if isNarrowed, snapshot.transactionCount > 0 {
        Section {
          totalsSummary(snapshot)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
      }
    }
  }

  @ViewBuilder
  private func dateSection(
    _ section: RegisterSnapshot.DateSection,
    prefetchRowID: String? = nil,
    isFirst: Bool = false,
    isLast: Bool = false
  ) -> some View {
    // Rows run pending, transactions, schedules; the card ends on the last one.
    let lastScheduleID = isLast ? section.schedules.last?.id : nil
    let lastTransactionID = isLast && section.schedules.isEmpty ? section.transactions.last?.id : nil
    let lastPendingID = isLast && section.schedules.isEmpty && section.transactions.isEmpty ? section.pending.last?.id : nil
    Section {
      ForEach(section.pending) { row in
        PendingTransactionRow(
          row: row,
          showsAccount: showsAccount,
          currencyFormat: model.currencyFormat,
          onRejectedTap: { pendingRowAction = row }
        )
        .registerRowChrome(closesCard: row.id == lastPendingID)
      }
      ForEach(section.transactions) { transaction in
        registerRow(for: transaction, closesCard: transaction.id == lastTransactionID)
          .onAppear(perform: transaction.id == prefetchRowID ? { loadOlderAhead(from: transaction.id) } : nil)
      }
      ForEach(section.schedules) { schedule in
        scheduleRow(schedule, showsNextDate: false, closesCard: schedule.id == lastScheduleID)
      }
    } header: {
      Text(LedgerDate.friendlyString(fromISO: section.date))
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Theme.textPrimary)
        .textCase(nil)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(
          Theme.surfaceMuted,
          in: UnevenRoundedRectangle(
            topLeadingRadius: isFirst ? Theme.Radius.card : 0,
            topTrailingRadius: isFirst ? Theme.Radius.card : 0,
            style: .continuous
          )
        )
        .listRowInsets(EdgeInsets())
    }
    .listSectionMargins(.vertical, 0)
  }

  private func scheduleRow(_ schedule: ScheduledTransaction, showsNextDate: Bool, closesCard: Bool = false) -> some View {
    Button {
      editingSchedule = schedule
    } label: {
      ScheduledTransactionRow(schedule: schedule, showsAccount: showsAccount, showsNextDate: showsNextDate)
    }
    .buttonStyle(.plain)
    // Schedules can't be picked; while selecting they only take up space.
    .disabled(selection != nil)
    .accessibilityHint(selection == nil ? "Opens this scheduled transaction." : "")
    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
      if selection == nil {
        Button("Edit") {
          editingSchedule = schedule
        }
      }
    }
    .registerRowChrome(closesCard: closesCard)
  }

  private func registerRow(for transaction: Transaction, closesCard: Bool = false) -> some View {
    TransactionRow(
      transaction: transaction,
      showsAccount: showsAccount,
      currencyFormat: model.currencyFormat,
      isBusy: false,
      onOpen: {
        if selection != nil {
          toggleSelection(transaction)
        } else {
          editingTransaction = transaction
        }
      },
      onChangeStatus: { changeStatus(transaction) },
      syncStatus: model.syncStatus(forTransactionID: transaction.id),
      isSelected: selection.map { $0[transaction.id] != nil }
    )
    .equatable()
    // Selecting turns the row into a checkbox; row actions wait until Done.
    // A swipe right does what the status circle does. A row with no
    // leading action let the List treat the swipe as a tap and open it.
    .swipeActions(edge: .leading, allowsFullSwipe: true) {
      if selection == nil {
        switch transaction.registerStatus {
        case .new:
          Button {
            approve(transaction)
          } label: {
            Label("Approve", systemImage: "checkmark")
          }
          // The colour of the New dot that approving clears.
          .tint(Theme.newStatus)
        case .uncleared:
          Button {
            toggleCleared(transaction)
          } label: {
            Label("Clear", systemImage: "checkmark")
          }
          .tint(Theme.inflow)
        case .cleared:
          Button {
            toggleCleared(transaction)
          } label: {
            Label("Unclear", systemImage: "arrow.uturn.backward")
          }
          .tint(.gray)
        case .reconciled:
          EmptyView()
        }
      }
      if selection == nil, transaction.isToConfirm {
        Button {
          confirmAmount(transaction)
        } label: {
          Label("Confirm", systemImage: "checkmark.seal")
        }
        .tint(Theme.toConfirm)
      }
    }
    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
      if selection == nil {
        Button(role: .destructive) {
          transactionPendingDeletion = transaction
        } label: {
          Label("Delete", systemImage: "trash")
        }
        .tint(Theme.cancellation)
      }
    }
    .contextMenu {
      if selection == nil {
        Button {
          startSelecting(with: transaction)
        } label: {
          Label("Select", systemImage: "checkmark.circle")
        }
        Divider()
        if !transaction.approved {
          Button {
            approve(transaction)
          } label: {
            Label("Approve", systemImage: "checkmark")
          }
        }
        if transaction.isToConfirm {
          Button {
            confirmAmount(transaction)
          } label: {
            Label("Confirm Amount", systemImage: "checkmark.seal")
          }
        }
        Button {
          editingTransaction = transaction
        } label: {
          Label("Edit", systemImage: "pencil")
        }
        Button {
          model.presentCapture(
            CaptureRequest(
              kind: .draft(TransactionDraft(duplicating: transaction)),
              connectionFingerprint: model.settings.connectionFingerprint,
              origin: .presetDraft
            )
          )
        } label: {
          Label("Duplicate for Today", systemImage: "plus.square.on.square")
        }
        Button(role: .destructive) {
          transactionPendingDeletion = transaction
        } label: {
          Label("Delete", systemImage: "trash")
        }
      }
    }
    .registerRowChrome(closesCard: closesCard)
  }

  private var searchQuery: RegisterQuery? {
    RegisterQuery.parse(searchText, currencyFormat: model.currencyFormat)
  }

  private var searchFetchKey: String {
    [
      searchQuery?.raw ?? "",
      scope.accountID ?? "all",
      categoryID ?? "",
      dateRange?.lowerBound ?? "",
      dateRange?.upperBound ?? "",
      showingUnapprovedQueue ? "unapproved" : "",
      model.settings.planID,
    ].joined(separator: "|")
  }

  /// What decides which loaded rows this register lists, so Load older
  /// feedback is only shown for the filters it was measured under.
  private var olderPageFilterKey: String {
    [
      searchFetchKey,
      unclearedOnly ? "uncleared" : "",
      uncategorisedOnly ? "uncategorised" : "",
      toConfirmOnly ? "confirm" : "",
      toClaimOnly ? "claim" : "",
      unapprovedOnly ? "unapproved-only" : "",
    ].joined(separator: "|")
  }

  @ViewBuilder
  private func searchCoverageSection(_ snapshot: RegisterSnapshot) -> some View {
    if searchQuery != nil {
      Section {
        Text(
          registerSearchStatusCopy(
            shown: snapshot.transactionCount,
            scheduled: snapshot.scheduleCount,
            hasMore: searchPage.hasMore,
            loading: searchPage.loading,
            error: searchPage.error
          )
        )
          .font(.footnote)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
      }
    }
  }

  @ViewBuilder
  private func emptyRegisterSection(_ snapshot: RegisterSnapshot) -> some View {
    if snapshot.isEmpty, model.ledgerPhase == .loaded, !model.isFillingHorizon {
      Section {
        Group {
          if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ContentUnavailableView.search
          } else if unclearedOnly || uncategorisedOnly || toConfirmOnly || toClaimOnly || (unapprovedOnly && scope != .unapproved) {
            ContentUnavailableView(
              "Nothing matches",
              systemImage: "line.3.horizontal.decrease",
              description: Text(
                hasOlderForThisRegister && !showingUnapprovedQueue
                  ? "Clear the filter, or search further back."
                  : "Clear the filter to see transactions again."
              )
            )
          } else if showingUnapprovedQueue, model.unapprovedQueuePhase.isLoading {
            // The queue is loaded on demand now, so this flow has a moment of
            // waiting that must not read as "nothing to approve".
            ContentUnavailableView {
              ProgressView()
            } description: {
              Text("Loading new transactions...")
            }
          } else if showingUnapprovedQueue, let message = model.unapprovedQueuePhase.errorMessage {
            ContentUnavailableView(
              "Could not load new transactions",
              systemImage: "exclamationmark.triangle",
              description: Text(message)
            )
          } else if scope == .unapproved {
            emptyState("No new transactions")
          } else if hasOlderForThisRegister {
            emptyState(
              "No recent transactions",
              description:
                stalledOlderWalk(snapshot) == nil
                  ? "Looking for older transactions…"
                  : "Search further back to see earlier activity."
            )
          } else {
            emptyState("No Transactions", description: "Transactions you add will appear here.")
          }
        }
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
      }
    }
  }

  /// A register empty state. At accessibility sizes the title takes two
  /// lines at most and shrinks before it breaks inside a word, and the
  /// description steps down a text size at a time until its longest word
  /// fits the width; other sizes keep the system layout.
  private func emptyState(_ title: String, description: String? = nil) -> some View {
    let large = mastheadTypeSize.isAccessibilitySize
    return ContentUnavailableView {
      Label {
        Text(title)
          .lineLimit(large ? 2 : nil)
          .minimumScaleFactor(large ? 0.5 : 1)
      } icon: {
        Image(systemName: "tray")
      }
    } description: {
      if let description {
        if large {
          let words = description.split(separator: " ")
          let sizes = DynamicTypeSize.allCases.filter { $0.isAccessibilitySize && $0 <= mastheadTypeSize }
          ViewThatFits(in: .horizontal) {
            ForEach(sizes.reversed(), id: \.self) { size in
              VStack(spacing: 0) {
                // Unseen, and as wide as the widest word: the width this
                // size needs. One line high and pinned to the top, so the
                // row's text baselines stay the sentence's own.
                ZStack {
                  ForEach(words.indices, id: \.self) { index in
                    Text(words[index])
                  }
                }
                .frame(height: 0, alignment: .top)
                .hidden()
                Text(description)
                  .frame(idealWidth: 0)
              }
              .dynamicTypeSize(size)
            }
          }
        } else {
          Text(description)
        }
      }
    }
  }

  @ViewBuilder
  private var olderTransactionsErrorSection: some View {
    if let error = model.olderTransactionsError {
      Section {
        VStack(alignment: .leading, spacing: 8) {
          Text("Couldn’t load older transactions")
            .font(.subheadline.weight(.semibold))
          Text(error)
            .font(.footnote)
            .foregroundStyle(.secondary)
          Button("Try Again") {
            Task { await model.retryIncompleteRegisterFill(scope: olderScope) }
          }
          .buttonStyle(.bordered)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
        .accessibilityElement(children: .combine)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
      }
    }
  }

  /// Rows from the end of the register at which the next older page starts
  /// loading, so it has usually landed before the reader reaches the bottom.
  private static let olderPagePrefetchDistance = 40

  /// Older loads one footer appearance runs before it stops and offers to
  /// search further. An account register pages its own history, so every
  /// load lists rows unless a filter hides them; a register that filters the
  /// plan-wide pages (several accounts, a category, Uncleared) can go many
  /// pages without one, and this bounds that walk.
  private static let olderLoadsPerWalk = 10

  /// What the server narrows this register's older pages to: the one account
  /// it lists, and a report drill-down's dates. Categories stay local: the
  /// server matches a row's own category, not its split lines.
  private var olderScope: OlderTransactionsScope {
    OlderTransactionsScope(accountID: countableAccountID, dateRange: dateRange)
  }

  /// Whether older loads can still list rows here.
  private var hasOlderForThisRegister: Bool {
    model.hasOlderTransactions(in: olderScope)
  }

  /// The row whose appearance fetches the next older page ahead of the
  /// reader. A list too short to fill a couple of screens gets none: its
  /// footer loads as it comes into view instead. Nor does a row that already
  /// fetched one: it only stays the trigger when that page added nothing this
  /// register lists, and the footer's walk owns that case.
  private func olderPagePrefetchRowID(_ snapshot: RegisterSnapshot) -> String? {
    guard
      searchQuery == nil,
      !showingUnapprovedQueue,
      hasOlderForThisRegister,
      !model.isFillingHorizon,
      model.ledgerPhase == .loaded
    else {
      return nil
    }
    // Future-dated rows sit in the Scheduled disclosure, not in the list.
    let listedCount = snapshot.currentDateSections.reduce(0) { $0 + $1.transactions.count }
    guard listedCount > Self.olderPagePrefetchDistance * 2 else {
      return nil
    }
    var remaining = Self.olderPagePrefetchDistance
    for section in snapshot.currentDateSections.reversed() {
      if remaining <= section.transactions.count {
        let rowID = section.transactions[section.transactions.count - remaining].id
        return rowID == olderPagePrefetchedRowID ? nil : rowID
      }
      remaining -= section.transactions.count
    }
    return nil
  }

  private func loadOlderAhead(from rowID: String) {
    olderPagePrefetchedRowID = rowID
    Task { await model.loadOlderTransactions(in: olderScope) }
  }

  @ViewBuilder
  private func loadOlderTransactionsSection(_ snapshot: RegisterSnapshot) -> some View {
    if let query = searchQuery, !showingUnapprovedQueue {
      if searchPage.hasMore || searchPage.error != nil {
        Section {
          VStack(alignment: .leading, spacing: 8) {
            if let error = searchPage.error {
              Text("Couldn’t search older transactions")
                .font(.subheadline.weight(.semibold))
              Text(error)
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            Button {
              Task { await loadOlderSearchMatches(query) }
            } label: {
              HStack(spacing: 8) {
                if searchPage.loadingMore {
                  ProgressView()
                }
                Text(searchPage.loadingMore ? "Loading older matches…" : "Load older matches")
              }
              .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(searchPage.loadingMore)
            .accessibilityHint("Loads the next page of older matching transactions.")
          }
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
        }
      }
    } else if !showingUnapprovedQueue, !model.isFillingHorizon, model.ledgerPhase == .loaded,
              model.olderTransactionsError == nil {
      let stalledWalk = stalledOlderWalk(snapshot)
      if hasOlderForThisRegister {
        Section {
          Group {
            if let stalledWalk, !model.isLoadingOlderTransactions {
              // Only a filtered view of plan-wide pages gets here: a walk
              // found nothing it lists, so the next one waits for a tap.
              VStack(spacing: 8) {
                if let searchedBack = model.olderTransactionsSearchedBackDate(in: olderScope) {
                  Text("Nothing older in this view back to \(LedgerDate.shortDateString(fromISO: searchedBack)).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                }
                Button {
                  // The loading row that replaces this button runs the walk.
                  olderWalkAnnounces = true
                  olderPageTap = nil
                } label: {
                  Text("Search further back")
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Searches older transactions for rows in this view.")
              }
            } else {
              HStack(spacing: 8) {
                ProgressView()
                Text("Loading older transactions…")
                  .font(.footnote)
                  .foregroundStyle(.secondary)
              }
              .frame(maxWidth: .infinity)
              .padding(.vertical, 8)
              .accessibilityElement(children: .combine)
              // Runs whenever the footer is on screen with a new row count, so
              // a load that leaves it in view starts the next one.
              .task(id: "\(model.ledgerPageGeneration)|\(olderPageFilterKey)|\(snapshot.transactionCount)") {
                await walkOlder(from: snapshot.transactionCount)
              }
            }
          }
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
        }
      } else if !snapshot.isEmpty {
        Section {
          VStack(spacing: 2) {
            Text("No older transactions")
              .font(.footnote.weight(.semibold))
            if let earliest = snapshot.currentDateSections.last?.date ?? snapshot.disclosureDateSections.last?.date {
              Text("Earliest transaction here: \(LedgerDate.shortDateString(fromISO: earliest)).")
                .font(.footnote)
            }
          }
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 8)
          .accessibilityElement(children: .combine)
          .listRowBackground(Color.clear)
          .listRowSeparator(.hidden)
        }
      }
    }
  }

  /// The rows this register lists from the loaded ledger right now, counted
  /// as the snapshot counts them.
  private func listedTransactionCount() -> Int {
    visibleTransactions(scopedLedger: scoped(model.transactions), approvalScoped: []).count
  }

  /// The last walk that ended without listing a row, while it still holds:
  /// same ledger load, filters and row count.
  private func stalledOlderWalk(_ snapshot: RegisterSnapshot) -> OlderPageTap? {
    olderPageTap.flatMap {
      $0.generation == model.ledgerPageGeneration
        && $0.filterKey == olderPageFilterKey
        && $0.listedCount == snapshot.transactionCount ? $0 : nil
    }
  }

  /// Loads older pages until this register lists more than `listedCount`
  /// rows, its history runs out, or `olderLoadsPerWalk` loads found nothing it
  /// lists. That last case is remembered so the footer offers a further
  /// search rather than walking the plan again on its own.
  private func walkOlder(from listedCount: Int) async {
    let generation = model.ledgerPageGeneration
    let filterKey = olderPageFilterKey
    let announces = olderWalkAnnounces
    olderWalkAnnounces = false
    for _ in 0..<Self.olderLoadsPerWalk {
      // A load the prefetch row started is still running; let it land first.
      while model.isLoadingOlderTransactions {
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled else {
          return
        }
      }
      guard listedTransactionCount() == listedCount, hasOlderForThisRegister else {
        return
      }
      // Unstructured, so the footer scrolling away cancels the walk but not
      // the request in flight, which would land as an error.
      let scope = olderScope
      await Task { await model.loadOlderTransactions(in: scope) }.value
      // A refresh or filter change while the page loaded makes the count
      // meaningless; the footer starts a fresh walk for the new state.
      guard
        !Task.isCancelled,
        generation == model.ledgerPageGeneration,
        filterKey == olderPageFilterKey,
        model.olderTransactionsError == nil
      else {
        return
      }
      if !hasOlderForThisRegister {
        if announces {
          AccessibilityNotification.Announcement("No older transactions").post()
        }
        return
      }
      if listedTransactionCount() != listedCount {
        return
      }
    }
    olderPageTap = OlderPageTap(listedCount: listedCount, generation: generation, filterKey: filterKey)
    if announces {
      AccessibilityNotification.Announcement(
        model.olderTransactionsSearchedBackDate(in: olderScope).map {
          "Nothing older in this view back to \(LedgerDate.shortDateString(fromISO: $0))"
        } ?? "Nothing older in this view yet"
      ).post()
    }
  }

  private func approve(_ transaction: Transaction) {
    withAnimation(Theme.Motion.standard) {
      model.approveTransaction(transaction)
    }
  }

  private func confirmAmount(_ transaction: Transaction) {
    do {
      try withAnimation(Theme.Motion.standard) {
        try model.confirmTransactionAmount(transaction)
      }
    } catch {
      statusError = error.localizedDescription
    }
  }

  private func delete(_ transaction: Transaction) {
    Task {
      do {
        try await model.deleteTransaction(transaction)
      } catch {
        deleteError = error.localizedDescription
      }
    }
  }

  private var title: String {
    if let titleOverride {
      return titleOverride
    }
    if missingPayee {
      return "No payee"
    }
    if let payeeName, !payeeName.isEmpty {
      return payeeName
    }
    if categoryID == CategoryGroup.uncategorisedCategoryID {
      return "Uncategorised"
    }
    if categoryID != nil, let name = model.categoryName(forID: categoryID) {
      return name
    }
    switch scope {
    case .all:
      return "All Transactions"
    case .account(let id):
      return model.account(withID: id)?.name ?? "Account"
    case .unapproved:
      return "New"
    }
  }

  private func changeStatus(_ transaction: Transaction) {
    switch transaction.registerStatus.tap {
    case .approve:
      approve(transaction)
    case .toggleCleared:
      toggleCleared(transaction)
    case nil:
      return
    }
  }

  private func toggleCleared(_ transaction: Transaction) {
    Task {
      do {
        try await model.toggleTransactionCleared(transaction)
      } catch {
        statusError = error.localizedDescription
      }
    }
  }

  private var scopedAccount: Account? {
    guard let id = scope.accountID else {
      return nil
    }
    return model.account(withID: id)
  }

  private func lastReconciledSubtitle(ledger: [Transaction]) -> String {
    if let date = lastReconciledISODate(ledger: ledger) {
      return "Last reconciled: \(LedgerDate.friendlyString(fromISO: date))"
    }
    if model.ledgerPhase != .loaded || model.isFillingHorizon {
      return "Last reconciled: …"
    }
    return "Not reconciled"
  }

  private func currentBalance(for account: Account, ledger: [Transaction]) -> Int {
    RegisterCurrent.asOfTodayBalance(
      working: account.balance,
      transactions: ledger,
      accountID: account.id,
      today: Date.now.isoDateString
    )
  }

  private func headlineAccessibilityLabel(current: Int, working: Int) -> String {
    let currentText = MoneyCodec.displayString(for: current, currencyFormat: model.currencyFormat)
    guard current != working else {
      return currentText
    }
    let workingText = MoneyCodec.displayString(for: working, currencyFormat: model.currencyFormat)
    return "\(currentText). Working \(workingText) including posted scheduled."
  }

  /// Prefer `last_reconciled_date` from the accounts payload. If that field is
  /// missing (older Worker) or null, use the newest loaded reconciled row so
  /// a YNAB import still shows a date.
  private func lastReconciledISODate(ledger: [Transaction]) -> String? {
    if let date = scopedAccount?.lastReconciledDate, !date.isEmpty {
      return date
    }
    guard let accountID = scope.accountID else {
      return nil
    }
    let reconciledHere: (Transaction) -> Bool = { $0.accountID == accountID && $0.cleared == .reconciled }
    let loaded = ledger.lazy.filter(reconciledHere).map(\.date).max()
    let queued = model.unapprovedTransactions.lazy.filter(reconciledHere).map(\.date).max()
    return [loaded, queued].compactMap { $0 }.max()
  }

  @ViewBuilder
  private func scheduledDisclosureSection(_ snapshot: RegisterSnapshot) -> some View {
    scheduledDisclosureHeader(snapshot)
    if showsScheduledDays(snapshot) {
      ForEach(snapshot.disclosureDateSections) { section in
        dateSection(section)
      }
    }
  }

  /// Whether the expanded Scheduled disclosure lists its dated rows.
  private func showsScheduledDays(_ snapshot: RegisterSnapshot) -> Bool {
    !showingUnapprovedQueue && !(showsScheduledFailure && snapshot.disclosureDateSections.isEmpty)
      && snapshot.scheduledDisclosureCount > 0 && isScheduledExpanded
  }

  @ViewBuilder
  private func scheduledDisclosureHeader(_ snapshot: RegisterSnapshot) -> some View {
    if !showingUnapprovedQueue, showsScheduledFailure, snapshot.disclosureDateSections.isEmpty {
      Section {
        Button {
          Task { await model.refreshScheduledTransactions() }
        } label: {
          HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Couldn’t load scheduled transactions")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
              if let message = model.scheduledTransactionsPhase.errorMessage {
                Text(message)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(2)
              }
            }
            Spacer()
            if model.scheduledTransactionsPhase.isLoading {
              ProgressView()
                .controlSize(.small)
            } else {
              Text("Try Again")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
            }
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Theme.canvas)
        .listRowSeparator(.hidden)
        .accessibilityLabel("Couldn’t load scheduled transactions")
        .accessibilityHint("Double tap to try again.")
      }
    } else if !showingUnapprovedQueue, snapshot.scheduledDisclosureCount > 0 {
      Section {
        Button {
          withAnimation(Theme.Motion.standard) {
            toggleScheduledExpanded()
          }
        } label: {
          HStack(spacing: 10) {
            Image(systemName: "chevron.right")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(.secondary)
              .rotationEffect(.degrees(isScheduledExpanded ? 90 : 0))
            Text("Scheduled")
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(Theme.textPrimary)
              // One word: shrink a little rather than hyphenate at the largest sizes.
              .lineLimit(1)
              .minimumScaleFactor(0.8)
            Spacer()
            Text("\(snapshot.scheduledDisclosureCount)")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
        .listRowInsets(EdgeInsets())
        .listRowBackground(Theme.canvas)
        .listRowSeparator(.hidden)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Scheduled")
        .accessibilityValue("\(isScheduledExpanded ? "Expanded" : "Collapsed"), \(snapshot.scheduledDisclosureCount)")
        .accessibilityHint(isScheduledExpanded ? "Collapses scheduled transactions." : "Expands scheduled transactions.")
      }
    }
  }

  private var showsScheduledFailure: Bool {
    model.scheduledTransactionsPhase.errorMessage != nil
  }

  private var scheduledExpansionKey: String {
    scope.accountID ?? "all"
  }

  private var isScheduledExpanded: Bool {
    scheduledExpandedAccountIDs.contains(scheduledExpansionKey)
  }

  private var scheduledExpandedAccountIDs: Set<String> {
    Set(expandedScheduleAccountIDs.split(separator: ",", omittingEmptySubsequences: true).map(String.init))
  }

  private func toggleScheduledExpanded() {
    var ids = scheduledExpandedAccountIDs
    if ids.contains(scheduledExpansionKey) {
      ids.remove(scheduledExpansionKey)
    } else {
      ids.insert(scheduledExpansionKey)
    }
    expandedScheduleAccountIDs = ids.sorted().joined(separator: ",")
  }

  private var accountSchedules: [ScheduledTransaction] {
    model.scheduledTransactions
      .filter { schedule in
        guard !schedule.deleted else {
          return false
        }
        if let accountID = scope.accountID, schedule.accountID != accountID {
          return false
        }
        if let accountIDs, !accountIDs.isEmpty, !accountIDs.contains(schedule.accountID) {
          return false
        }
        return true
      }
      .sorted { left, right in
        if left.dateNext != right.dateNext {
          return left.dateNext < right.dateNext
        }
        return left.id < right.id
      }
  }

  private var visibleSchedules: [ScheduledTransaction] {
    if showingUnapprovedQueue || unclearedOnly || uncategorisedOnly || toConfirmOnly || toClaimOnly {
      return []
    }
    let query = searchQuery
    return accountSchedules.filter { schedule in
      if let categoryID, !Self.scheduleMatchesCategory(schedule, categoryID: categoryID) {
        return false
      }
      if let categoryIDs, !categoryIDs.isEmpty,
         !categoryIDs.contains(where: { Self.scheduleMatchesCategory(schedule, categoryID: $0) }) {
        return false
      }
      if let dateRange, !dateRange.contains(schedule.dateNext) {
        return false
      }
      return scheduleMatchesSearch(schedule, query: query)
    }
  }

  /// A schedule's category, read as the report reads a transaction's: the
  /// parent or any live line. "Uncategorised" means a line with neither a
  /// category nor a transfer; a plain transfer is a transfer, not a gap.
  private static func scheduleMatchesCategory(_ schedule: ScheduledTransaction, categoryID: String) -> Bool {
    let lines = schedule.activeSubtransactions
    if categoryID == CategoryGroup.uncategorisedCategoryID {
      guard schedule.categoryID == nil else { return false }
      if lines.isEmpty {
        return schedule.transferAccountID == nil
      }
      return lines.contains { $0.categoryID == nil && $0.transferAccountID == nil }
    }
    return schedule.categoryID == categoryID || lines.contains { $0.categoryID == categoryID }
  }

  private func scheduleMatchesSearch(_ schedule: ScheduledTransaction, query: RegisterQuery?) -> Bool {
    guard let query else {
      return true
    }
    var fields = RegisterSearchFields(
      payeeName: schedule.payeeID.flatMap { model.payee(withID: $0)?.name },
      memo: schedule.memo,
      categoryName: model.categoryName(forID: schedule.categoryID),
      accountName: model.account(withID: schedule.accountID)?.name,
      amountMilli: schedule.amount,
      lines: schedule.activeSubtransactions.map {
        RegisterSearchLine(
          payeeName: nil,
          memo: $0.memo,
          categoryName: model.categoryName(forID: $0.categoryID),
          amountMilli: $0.amount
        )
      }
    )
    if let transferAccountID = schedule.transferAccountID {
      fields.accountName = fields.accountName ?? model.account(withID: transferAccountID)?.name
      if "Transfer".localizedStandardContains(query.text) {
        return true
      }
    }
    return query.matches(fields)
  }

  private func scoped(_ transactions: [Transaction]) -> [Transaction] {
    transactions.filter { transaction in
      if let accountID = scope.accountID, transaction.accountID != accountID {
        return false
      }
      return RegisterReportFilter.include(
        transaction,
        categoryID: categoryID,
        categoryIDs: categoryIDs,
        payeeID: payeeID,
        payeeName: payeeName,
        missingPayee: missingPayee,
        dateRange: dateRange,
        accountIDs: accountIDs,
        amountFilter: amountFilter,
        refundCategoryIDs: refundCategoryIDs,
        excludePlainTransfers: excludePlainTransfers
      )
    }
  }

  private var isNarrowed: Bool {
    !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      || unclearedOnly
      || uncategorisedOnly
      || toConfirmOnly
      || toClaimOnly
      || showingUnapprovedQueue
      || categoryID != nil
      || categoryIDs?.isEmpty == false
      || payeeID != nil
      || missingPayee
      || payeeName != nil
      || dateRange != nil
      || accountIDs?.isEmpty == false
      || amountFilter != nil
      || excludePlainTransfers
  }

  private func totalsSummary(_ snapshot: RegisterSnapshot) -> some View {
    let inflow = snapshot.inflow
    let outflow = snapshot.outflow
    let net = inflow - outflow

    return VStack(spacing: 8) {
      Text("\(snapshot.transactionCount) transaction\(snapshot.transactionCount == 1 ? "" : "s")")
        .font(.caption)
        .foregroundStyle(.secondary)
      let stacked = mastheadTypeSize.isAccessibilitySize
      let inColumn = summaryColumn("Money In", amount: inflow, MoneyCodec.displayString(for: inflow, currencyFormat: model.currencyFormat), colour: Theme.inflow, stacked: stacked)
      let outColumn = summaryColumn("Money Out", amount: outflow, MoneyCodec.displayString(for: outflow, currencyFormat: model.currencyFormat), colour: Theme.outflow, stacked: stacked)
      let netColumn = summaryColumn("Net", amount: net, MoneyCodec.signedDisplayString(for: net, currencyFormat: model.currencyFormat), colour: Theme.amountColour(net), stacked: stacked)
      // At accessibility sizes one under another: three abreast broke the
      // labels and figures inside their words.
      if stacked {
        VStack(alignment: .leading, spacing: 8) {
          inColumn
          outColumn
          netColumn
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        HStack {
          inColumn
          Spacer()
          outColumn
          Spacer()
          netColumn
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity)
    .cardSurface()
  }

  private func summaryColumn(_ label: String, amount: Int, _ value: String, colour: Color, stacked: Bool) -> some View {
    VStack(alignment: stacked ? .leading : .center, spacing: 2) {
      Text(label)
        .font(.caption)
        .foregroundStyle(.secondary)
      Text(value)
        .font(.footnote.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(colour)
        .lineLimit(stacked ? 1 : nil)
        .minimumScaleFactor(stacked ? 0.5 : 1)
        .rollingNumber(amount)
    }
  }

  private func showsRegisterFilterMenu(_ counts: RegisterFilterCounts) -> Bool {
    (scope != .unapproved && (counts.unapproved > 0 || unapprovedOnly))
      || counts.uncleared > 0 || unclearedOnly
      || counts.uncategorised > 0 || uncategorisedOnly
      || counts.toConfirm > 0 || toConfirmOnly
      || counts.toClaim > 0 || toClaimOnly
  }

  private var showingUnapprovedQueue: Bool {
    scope == .unapproved || unapprovedOnly
  }

  private var showsAccount: Bool {
    switch scope {
    case .all, .unapproved:
      return true
    case .account:
      return false
    }
  }

  private func reviewNewMenuTitle(_ unapprovedCount: Int) -> String {
    unapprovedCount == 0
      ? "Review new transactions"
      : "Review \(unapprovedCount) new transaction\(unapprovedCount == 1 ? "" : "s")"
  }

  private func unclearedMenuTitle(_ unclearedCount: Int) -> String {
    unclearedCount == 0
      ? "Show uncleared"
      : "Show \(unclearedCount) uncleared"
  }

  private func uncategorisedMenuTitle(_ uncategorisedCount: Int) -> String {
    uncategorisedCount == 0
      ? "Show uncategorised"
      : "Show \(uncategorisedCount) uncategorised"
  }

  private func toConfirmMenuTitle(_ toConfirmCount: Int) -> String {
    toConfirmCount == 0
      ? "Show to confirm"
      : "Show \(toConfirmCount) to confirm"
  }

  private func toClaimMenuTitle(_ toClaimCount: Int) -> String {
    toClaimCount == 0
      ? "Show to claim"
      : "Show \(toClaimCount) to claim"
  }

  private var activeRegisterFilterSummary: String? {
    var parts: [String] = []
    if unapprovedOnly { parts.append("new") }
    if unclearedOnly { parts.append("uncleared") }
    if uncategorisedOnly { parts.append("uncategorised") }
    if toConfirmOnly { parts.append("to confirm") }
    if toClaimOnly { parts.append("to claim") }
    guard !parts.isEmpty else {
      return nil
    }
    if parts.count == 1 {
      switch parts[0] {
      case "new": return "Showing new transactions"
      case "uncleared": return "Showing uncleared transactions"
      case "to confirm": return "Showing transactions to confirm"
      case "to claim": return "Showing transactions to claim"
      default: return "Showing uncategorised transactions"
      }
    }
    return "Showing \(ListFormatter.localizedString(byJoining: parts)) transactions"
  }

  private func clearRegisterFilters() {
    unapprovedOnly = false
    unclearedOnly = false
    uncategorisedOnly = false
    toConfirmOnly = false
    toClaimOnly = false
  }

  private func filterCounts(scopedLedger: [Transaction], approvalScoped: [Transaction]) -> RegisterFilterCounts {
    var uncleared = 0
    var uncategorised = 0
    var toConfirm = 0
    var toClaim = 0
    for transaction in scopedLedger {
      if transaction.cleared == .uncleared { uncleared += 1 }
      if transaction.isUncategorised { uncategorised += 1 }
      if transaction.isToConfirm { toConfirm += 1 }
      if transaction.isToClaim { toClaim += 1 }
    }
    return RegisterFilterCounts(
      // The New register has no "Review new" filter, so it never reads this.
      unapproved: scope == .unapproved ? 0 : unapprovedCount(approvalScoped: approvalScoped),
      uncleared: uncleared,
      uncategorised: uncategorised,
      toConfirm: toConfirm,
      toClaim: toClaim
    )
  }

  private func unapprovedCount(approvalScoped: [Transaction]) -> Int {
    // The queue is fetched only when this flow opens, so until then the register
    // has no rows to count and stands the matching server count in instead --
    // otherwise the way into the flow would be hidden behind a count of zero.
    // A register narrowed to one account asks for that account's own count; only
    // a multi-account selection has no matching count, and that case loads the
    // queue (see `loadsQueueEagerly`).
    if model.unapprovedQueuePhase != .loaded, !loadsQueueEagerly {
      return model.unapprovedBadgeCount(forAccountID: countableAccountID)
    }
    return approvalScoped.count
  }

  /// Whether this render reads the queue's rows at all: for the list itself,
  /// or for a count that the server's number can't stand in for.
  private var needsApprovalRows: Bool {
    showingUnapprovedQueue || model.unapprovedQueuePhase == .loaded || loadsQueueEagerly
  }

  /// Identifies this register to the model's queue ownership set. Derived from
  /// the register's own scope rather than a fresh UUID: SwiftUI may rebuild a
  /// view's state without `onDisappear` firing, and a stale token would keep the
  /// viewer set non-empty forever, re-walking the queue on every later refresh.
  private var queueViewerID: String {
    let accounts = accountIDs.map { $0.sorted().joined(separator: ",") } ?? ""
    return "\(scope)|\(accounts)|\(categoryID ?? "")"
  }

  /// Refetches the scoped count whenever the register's scope or the ledger
  /// itself moves, so a local write cannot leave a stale badge behind.
  private var unapprovedCountScopeKey: String {
    "\(countableAccountID ?? "all")|\(model.ledgerPageGeneration)"
  }

  /// A register narrowed by anything the count endpoint cannot express keeps
  /// loading the queue, exactly as it did before. The endpoint scopes by plan,
  /// by one account, and by date; a category drill-down or a
  /// date-ranged drill-down (Reflect) has no matching count, and neither does a
  /// multi-account selection -- showing the plan-wide number in any of those
  /// would overstate "Review N new transactions".
  private var loadsQueueEagerly: Bool {
    if categoryID != nil || dateRange != nil { return true }
    // An empty selection is "no account filter"; exactly one is countable.
    guard let accountIDs, !accountIDs.isEmpty else { return false }
    return accountIDs.count > 1
  }

  /// The single account this register is narrowed to, if any -- from the scope
  /// or from a one-account selection. Both can be counted by the endpoint.
  private var countableAccountID: String? {
    if let id = scope.accountID { return id }
    guard let accountIDs, accountIDs.count == 1 else { return nil }
    return accountIDs.first
  }

  private func visibleTransactions(scopedLedger: [Transaction], approvalScoped: [Transaction]) -> [Transaction] {
    let query = searchQuery
    let source = showingUnapprovedQueue ? approvalScoped : scopedLedger
    let local = source.filter { transaction in
      if unclearedOnly, transaction.cleared != .uncleared {
        return false
      }
      if uncategorisedOnly, !transaction.isUncategorised {
        return false
      }
      if toConfirmOnly, !transaction.isToConfirm {
        return false
      }
      if toClaimOnly, !transaction.isToClaim {
        return false
      }
      if showingUnapprovedQueue, transaction.approved {
        return false
      }
      guard let query else {
        return true
      }
      return query.matches(transaction.registerSearchFields)
    }
    guard let query, !showingUnapprovedQueue else {
      return local
    }
    var merged: [String: Transaction] = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
    for hit in model.overlaying(searchPage.transactions) {
      if merged[hit.id] != nil { continue }
      if unclearedOnly, hit.cleared != .uncleared { continue }
      if uncategorisedOnly, !hit.isUncategorised { continue }
      if toConfirmOnly, !hit.isToConfirm { continue }
      if toClaimOnly, !hit.isToClaim { continue }
      // A hit joins the list only if it would have been in it unsearched:
      // the same account, category, payee, amount, date and transfer rules.
      if scoped([hit]).isEmpty { continue }
      if query.matches(hit.registerSearchFields) {
        merged[hit.id] = hit
      }
    }
    return merged.values.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
  }

  private var scopedPendingRows: [PendingRow] {
    model.pendingRows.filter { row in
      if let accountID = scope.accountID, row.accountID != accountID {
        return false
      }
      if let accountIDs, !accountIDs.isEmpty, !accountIDs.contains(row.accountID) {
        return false
      }
      if let categoryID, !row.matches(categoryID: categoryID) {
        return false
      }
      if let categoryIDs, !categoryIDs.isEmpty, !categoryIDs.contains(where: { row.matches(categoryID: $0) }) {
        return false
      }
      if let dateRange, !dateRange.contains(row.isoDate) {
        return false
      }
      return true
    }
  }

  private var visiblePendingRows: [PendingRow] {
    let query = searchQuery
    return scopedPendingRows.filter { row in
      if showingUnapprovedQueue {
        return false
      }
      if unclearedOnly, row.isCleared {
        return false
      }
      if uncategorisedOnly, row.categoryID != nil || row.splitLineCount > 0 {
        return false
      }
      if toConfirmOnly, !row.isToConfirm {
        return false
      }
      if toClaimOnly, row.claimStatus != MemoClaim.toClaim.rawValue {
        return false
      }
      guard let query else {
        return true
      }
      return query.matches(row.registerSearchFields)
    }
  }

  private func runRegisterSearch() async {
    guard let query = searchQuery, !showingUnapprovedQueue else {
      // Every appearance runs this; skip the write (and re-render) when idle.
      if searchPage != RegisterSearchPage() {
        searchPage = RegisterSearchPage()
      }
      return
    }
    try? await Task.sleep(nanoseconds: 300_000_000)
    guard !Task.isCancelled else {
      return
    }
    await fetchSearchPage(query: query, offset: 0, replacing: true)
  }

  private func loadOlderSearchMatches(_ query: RegisterQuery) async {
    guard let offset = searchPage.nextOffset, searchPage.hasMore else {
      return
    }
    await fetchSearchPage(query: query, offset: offset, replacing: false)
  }

  private func fetchSearchPage(query: RegisterQuery, offset: Int, replacing: Bool) async {
    if replacing {
      searchPage.loading = true
      searchPage.error = nil
    } else {
      searchPage.loadingMore = true
      searchPage.error = nil
    }
    do {
      let page = try await model.apiClient.fetchTransactions(
        planID: model.settings.planID,
        accountID: scope.accountID,
        offset: offset,
        sinceDate: dateRange?.lowerBound,
        untilDate: dateRange?.upperBound,
        q: query.raw
      )
      guard !Task.isCancelled else {
        return
      }
      if replacing {
        searchPage.transactions = page.transactions
      } else {
        let existing = Set(searchPage.transactions.map(\.id))
        searchPage.transactions.append(contentsOf: page.transactions.filter { !existing.contains($0.id) })
      }
      searchPage.query = query.raw
      searchPage.hasMore = page.hasMore
      searchPage.nextOffset = page.nextOffset
      searchPage.loading = false
      searchPage.loadingMore = false
      searchPage.error = nil
    } catch {
      guard !Task.isCancelled else {
        return
      }
      searchPage.loading = false
      searchPage.loadingMore = false
      searchPage.error = error.localizedDescription
      if replacing {
        searchPage.hasMore = true
      }
    }
  }
}

private struct AccountReconciliationSheet: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss

  @State private var accountID: String
  @State private var statementDate: String
  @State private var statementBalanceText: String
  @State private var preview: AccountReconciliationPreview?
  @State private var isLoadingPreview = false
  @State private var previewError: String?
  @State private var previewGeneration = 0
  @State private var confirmationChecked = false
  @State private var mismatch: ReconciliationMismatchDetail?
  @State private var errorMessage: String?
  @State private var operationSeed: String

  init(preferredAccountID: String?) {
    _accountID = State(initialValue: preferredAccountID ?? "")
    _statementDate = State(initialValue: Date.now.isoDateString)
    _statementBalanceText = State(initialValue: "")
    _operationSeed = State(initialValue: UUID().uuidString.lowercased())
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("Statement") {
          Picker("Account", selection: Binding(get: { accountID }, set: { value in
            markEdited(refreshingPreview: true) {
              accountID = value
            }
          })) {
            Text("Choose account").tag("")
            ForEach(model.accounts.sorted(by: accountSort), id: \.id) { account in
              Text(account.closed ? "\(account.name) (Closed)" : account.name).tag(account.id)
            }
          }
          DatePicker(
            "Statement date",
            selection: Binding(
              get: { Date(isoDateString: statementDate) ?? .now },
              set: { updateStatementDate($0.isoDateString) }
            ),
            displayedComponents: .date
          )
          TextField("Statement balance", text: Binding(get: { statementBalanceText }, set: { value in
            markEdited {
              statementBalanceText = value
            }
          }))
            // The balance must equal the projected one, which is negative for a card that is
            // owed on, and the decimal pad has no minus key on iPhone.
            .keyboardType(.numbersAndPunctuation)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          Text("Enter the exact currency balance shown on your statement, for example 123.45.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }

        Section {
          Text("Every cleared transaction dated on or before \(LedgerDate.friendlyString(fromISO: statementDate)) becomes reconciled. Uncleared transactions and later cleared transactions stay unchanged.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }

        Section("Review") {
          if isLoadingPreview {
            HStack(spacing: 10) {
              ProgressView()
              Text("Checking cleared transactions…")
                .foregroundStyle(.secondary)
            }
          } else if let preview {
            LabeledContent("Account", value: selectedAccount?.name ?? "Choose account")
            LabeledContent("Statement date", value: LedgerDate.friendlyString(fromISO: statementDate))
            LabeledContent("Current reconciled", value: MoneyCodec.signedDisplayString(for: preview.currentReconciledBalance, currencyFormat: model.currencyFormat))
            LabeledContent("Cleared to add", value: MoneyCodec.signedDisplayString(for: preview.projectedReconciledBalance - preview.currentReconciledBalance, currencyFormat: model.currencyFormat))
            LabeledContent("Projected balance", value: MoneyCodec.signedDisplayString(for: preview.projectedReconciledBalance, currencyFormat: model.currencyFormat))
            LabeledContent("Cleared candidates", value: "\(preview.candidateTransactionCount)")
            LabeledContent("Statement balance", value: reviewBalanceText)
            LabeledContent("Difference", value: reviewDifferenceText)
              .foregroundStyle(isPreviewExact ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.outflow))
            Toggle(isOn: $confirmationChecked) {
              Text("I understand that cleared transactions through this date will be locked in as reconciled.")
                .font(.subheadline)
            }
            .disabled(!isPreviewExact)
            if !isPreviewExact {
              Text(reviewRequirement)
                .font(.footnote)
                .foregroundStyle(Theme.outflow)
            }
            Button("Refresh review") {
              Task { await fetchPreview() }
            }
            .disabled(model.isSubmitting)
          } else {
            Text(previewError ?? "Choose an account and statement date to load the server reconciliation review.")
              .font(.footnote)
              .foregroundStyle(previewError == nil ? .secondary : Theme.outflow)
            Button("Review reconciliation") {
              Task { await fetchPreview() }
            }
            .disabled(accountID.isEmpty || isLoadingPreview || model.isSubmitting)
          }
        }

        if let mismatch {
          Section("Mismatch") {
            Text("Dismiss this sheet or update the statement details, then correct cleared transactions on or before \(LedgerDate.friendlyString(fromISO: statementDate)) before trying again.")
              .font(.footnote)
              .foregroundStyle(.secondary)
            LabeledContent("Already reconciled", value: MoneyCodec.displayString(for: mismatch.currentReconciledBalance, currencyFormat: model.currencyFormat))
            LabeledContent("Projected after this reconciliation", value: MoneyCodec.signedDisplayString(for: mismatch.projectedReconciledBalance, currencyFormat: model.currencyFormat))
            LabeledContent("Statement balance", value: MoneyCodec.signedDisplayString(for: mismatch.statementBalance, currencyFormat: model.currencyFormat))
            LabeledContent("Off by", value: MoneyCodec.signedDisplayString(for: mismatch.difference, currencyFormat: model.currencyFormat))
              .foregroundStyle(mismatch.difference == 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.outflow))
          }
        }

        if let errorMessage {
          Section {
            Text(errorMessage)
              .font(.footnote)
              .foregroundStyle(Theme.outflow)
          }
        }

        Section {
          Button(model.isSubmitting ? "Reconciling…" : "Confirm reconciliation") {
            Task { await confirm() }
          }
          .disabled(model.isSubmitting || !confirmationChecked || !isPreviewExact || outboxBlockReason != nil)
        } footer: {
          if let outboxBlockReason {
            Text(outboxBlockReason)
          }
        }
      }
      .scrollContentBackground(.hidden)
      .background(Theme.canvas)
      .navigationTitle("Reconcile")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            dismiss()
          }
          .disabled(model.isSubmitting)
        }
      }
      .task(id: reconcilePreviewInvalidationKey) {
        await fetchPreview()
      }
    }
  }

  private var selectedAccount: Account? {
    model.accounts.first { $0.id == accountID }
  }

  private var typedStatementBalance: Int? {
    MoneyCodec.milliunits(fromTyped: statementBalanceText, decimalDigits: model.currencyFormat?.decimalDigits)
  }

  private var reviewBalanceText: String {
    let amount = typedStatementBalance ?? 0
    return MoneyCodec.signedDisplayString(for: amount, currencyFormat: model.currencyFormat)
  }

  private var reviewDifference: Int? {
    guard let preview, let statementBalance = typedStatementBalance else {
      return nil
    }
    let difference = statementBalance.subtractingReportingOverflow(preview.projectedReconciledBalance)
    return difference.overflow ? nil : difference.partialValue
  }

  private var reviewDifferenceText: String {
    guard let reviewDifference else { return "Enter statement balance" }
    return MoneyCodec.signedDisplayString(for: reviewDifference, currencyFormat: model.currencyFormat)
  }

  private var isPreviewExact: Bool {
    preview != nil && !isLoadingPreview && previewError == nil && reviewDifference == 0
  }

  private var reviewRequirement: String {
    if typedStatementBalance == nil {
      return "Enter a valid statement balance."
    }
    return "The statement balance must exactly match the projected balance before confirmation."
  }

  private var reconcilePreviewInvalidationKey: String {
    var hasher = Hasher()
    hasher.combine(accountID)
    hasher.combine(statementDate)
    for transaction in model.transactions where transaction.accountID == accountID {
      hasher.combine(transaction.id)
      hasher.combine(transaction.date)
      hasher.combine(transaction.amount)
      hasher.combine(transaction.cleared)
      hasher.combine(transaction.deleted)
    }
    return String(hasher.finalize())
  }

  private func updateStatementDate(_ value: String) {
    markEdited(refreshingPreview: true) {
      statementDate = value
    }
  }

  private func markEdited(refreshingPreview: Bool = false, _ updates: () -> Void) {
    updates()
    if refreshingPreview {
      preview = nil
      previewError = nil
    }
    confirmationChecked = false
    mismatch = nil
    errorMessage = nil
  }

  private func fetchPreview() async {
    guard !accountID.isEmpty else {
      preview = nil
      previewError = nil
      return
    }
    guard Date(isoDateString: statementDate) != nil else {
      preview = nil
      previewError = "Choose a valid statement date."
      return
    }
    previewGeneration &+= 1
    let generation = previewGeneration
    let requestedAccountID = accountID
    let requestedStatementDate = statementDate
    isLoadingPreview = true
    previewError = nil
    defer {
      if generation == previewGeneration {
        isLoadingPreview = false
      }
    }

    do {
      let response = try await model.fetchAccountReconciliation(
        accountID: requestedAccountID,
        statementDate: requestedStatementDate
      )
      guard generation == previewGeneration,
            requestedAccountID == accountID,
            requestedStatementDate == statementDate else {
        return
      }
      preview = response
    } catch {
      guard generation == previewGeneration else { return }
      preview = nil
      previewError = error.localizedDescription
    }
  }

  /// Reconcile waits for this account's unsent changes.
  private var outboxBlockReason: String? {
    accountID.isEmpty ? nil : model.reconcileBlockReason(accountID: accountID)
  }

  private func confirm() async {
    guard isPreviewExact, confirmationChecked else {
      errorMessage = "Wait for an exact server review, then confirm the reconciliation."
      return
    }
    guard let statementBalance = typedStatementBalance else {
      errorMessage = "Enter a valid statement balance."
      return
    }

    do {
      _ = try await model.reconcileAccount(
        accountID: accountID,
        statementDate: statementDate,
        statementBalance: statementBalance,
        idempotencyKey: reconciliationKey(accountID: accountID, statementDate: statementDate, statementBalance: statementBalance)
      )
      dismiss()
    } catch let error as APIClientError {
      switch error {
      case .reconciliationMismatch(let detail):
        mismatch = detail
        errorMessage = nil
        confirmationChecked = false
        await fetchPreview()
      default:
        errorMessage = error.localizedDescription
      }
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  private func reconciliationKey(accountID: String, statementDate: String, statementBalance: Int) -> String {
    "reconcile-\(operationSeed)-\(stableHash("\(accountID):\(statementDate):\(statementBalance)"))"
  }

  private func stableHash(_ value: String) -> String {
    var hash: UInt32 = 2166136261
    for byte in value.utf8 {
      hash ^= UInt32(byte)
      hash = hash &* 16777619
    }
    return String(hash, radix: 36)
  }

  private func accountSort(_ left: Account, _ right: Account) -> Bool {
    if left.closed != right.closed {
      return !left.closed && right.closed
    }
    return left.name.localizedCaseInsensitiveCompare(right.name) == .orderedAscending
  }
}

enum RegisterStatus: Equatable {
  case new
  case uncleared
  case cleared
  case reconciled

  enum Tap: Equatable {
    case approve
    case toggleCleared
  }

  init(approved: Bool, cleared: ClearedState) {
    if !approved {
      self = .new
      return
    }
    switch cleared {
    case .reconciled:
      self = .reconciled
    case .cleared:
      self = .cleared
    case .uncleared:
      self = .uncleared
    }
  }

  var tap: Tap? {
    switch self {
    case .new:
      return .approve
    case .uncleared, .cleared:
      return .toggleCleared
    case .reconciled:
      return nil
    }
  }
}

extension Transaction {
  var registerStatus: RegisterStatus {
    RegisterStatus(approved: approved, cleared: cleared)
  }
}

private struct PendingTransactionRow: View {
  let row: PendingRow
  let showsAccount: Bool
  let currencyFormat: CurrencyFormat?
  let onRejectedTap: () -> Void

  var body: some View {
    // As a sent row does: accessibility sizes put the amount and its marks
    // under the payee, so neither is cut or broken across lines.
    HStack(alignment: .center, spacing: 4) {
      MoneyRow(spacing: 10) { stacks in
        VStack(alignment: .leading, spacing: 3) {
          Text(payeeDisplay)
            .font(.body.weight(.semibold))
            .foregroundStyle(Theme.textPrimary)
            .lineLimit(stacks ? nil : 1)
          Text(detailLine)
            .font(.footnote)
            .foregroundStyle(row.categoryID == nil && row.splitLineCount == 0 ? AnyShapeStyle(Theme.uncategorised) : AnyShapeStyle(.secondary))
            .lineLimit(stacks ? nil : 1)
          RegisterMemoLine(memo: row.memo ?? "")
        }
      } figure: { stacks in
        HStack(spacing: 4) {
          if let claim = MemoClaim(status: row.claimStatus, memo: row.memo) {
            ClaimMark(claim: claim)
          }
          if row.isToConfirm {
            EstimateMark()
          }
          Text(MoneyCodec.signedDisplayString(for: row.signedAmount, currencyFormat: currencyFormat))
            .font(.subheadline.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(Theme.registerAmountColour(row.signedAmount))
            .moneyFigure(stacks)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
      .onTapGesture {
        // Waiting or refused, an unsent row can be retried or discarded.
        if row.status != .sending {
          onRejectedTap()
        }
      }

      statusGlyph
    }
    .padding(.leading, 16)
    .padding(.trailing, 8)
    .padding(.vertical, 10)
    .flagRail(Theme.flagColour(named: row.flag.rawValue))
    .contentShape(Rectangle())
    .accessibilityElement(children: .combine)
    .accessibilityLabel(accessibilityLabel)
    .accessibilityHint(rejectedHint)
  }

  private var payeeDisplay: String {
    if let payee = row.payeeName, !payee.isEmpty {
      return payee
    }
    return "(No payee)"
  }

  private var detailLine: String {
    let category: String
    if row.splitLineCount > 0 {
      category = "Split (\(row.splitLineCount))"
    } else if let name = row.categoryName {
      category = name
    } else {
      category = "Uncategorised"
    }
    if showsAccount, !row.accountName.isEmpty {
      return "\(category) · \(row.accountName)"
    }
    return category
  }

  @ViewBuilder
  private var statusGlyph: some View {
    Group {
      switch row.status {
      case .sending:
        ProgressView()
          .controlSize(.small)
      case .waitingForConnection:
        Image(systemName: "clock")
          .font(.title3)
          .foregroundStyle(.tertiary)
      case .rejected:
        Image(systemName: "exclamationmark.circle")
          .font(.title3)
          .foregroundStyle(Theme.outflow)
      }
    }
    .frame(width: 44, height: 44)
  }

  private var accessibilityLabel: String {
    switch row.status {
    case .sending:
      return "Sending \(payeeDisplay)"
    case .waitingForConnection:
      return "\(payeeDisplay) waiting to sync"
    case .rejected:
      return "\(payeeDisplay) failed to sync"
    }
  }

  private var rejectedHint: String {
    if case .rejected = row.status {
      return "Double tap to retry or discard."
    }
    return ""
  }
}

/// Equatable without its actions so a register pass that leaves the row's
/// data alone skips it. The actions only reach the register's state and this
/// row's transaction, which equality covers.
struct TransactionRow: View, Equatable {
  let transaction: Transaction
  let showsAccount: Bool
  let currencyFormat: CurrencyFormat?
  let isBusy: Bool
  let onOpen: () -> Void
  let onChangeStatus: () -> Void
  /// Set while the row has changes the server has not acknowledged.
  var syncStatus: PendingRow.Status? = nil
  /// Set in selection mode: whether this row is picked. A tap then toggles it.
  var isSelected: Bool? = nil
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  static func == (lhs: TransactionRow, rhs: TransactionRow) -> Bool {
    lhs.transaction == rhs.transaction
      && lhs.showsAccount == rhs.showsAccount
      && lhs.currencyFormat == rhs.currencyFormat
      && lhs.isBusy == rhs.isBusy
      && lhs.syncStatus == rhs.syncStatus
      && lhs.isSelected == rhs.isSelected
  }

  var body: some View {
    // Accessibility sizes put the amount under the payee so neither is cut.
    let claim = transaction.claim
    HStack(alignment: .center, spacing: 4) {
      Button(action: onOpen) {
        HStack(alignment: .center, spacing: 10) {
          if let isSelected {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
              .font(.title3)
              .foregroundStyle(isSelected ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.tertiary))
              .contentTransition(.symbolEffect(.replace))
              .animation(Theme.Motion.standard, value: isSelected)
              .accessibilityHidden(true)
          }
          MoneyRow(spacing: 10) { stacks in
            VStack(alignment: .leading, spacing: 3) {
              Text(payeeDisplay)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                // From extra-extra-large up a payee that does not fit beside
                // its amount goes onto a second line instead of being cut.
                .lineLimit(stacks ? nil : (dynamicTypeSize >= .xxLarge ? 2 : 1))
              Text(detailLine)
                .font(.footnote)
                .foregroundStyle(transaction.isUncategorised ? AnyShapeStyle(Theme.uncategorised) : AnyShapeStyle(.secondary))
                .lineLimit(stacks ? nil : 1)
              RegisterMemoLine(memo: transaction.memo ?? "")
            }
          } figure: { stacks in
            HStack(spacing: 4) {
              syncGlyph
              if let claim {
                ClaimMark(claim: claim, claimedOn: transaction.claimDay)
              }
              if transaction.isToConfirm {
                EstimateMark()
              }
              Text(MoneyCodec.signedDisplayString(for: transaction.amount, currencyFormat: currencyFormat))
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Theme.registerAmountColour(transaction.amount))
                // Beside the payee the amount keeps its own width, so a
                // narrow row shortens the payee and never parts the minus
                // from its figure.
                .moneyFigure(stacks)
            }
          }
        }
        // The frame first: stacked, nothing else fills the row, and the space
        // beside the text must open the transaction too.
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(isSelected == true ? .isSelected : [])
      .accessibilityHint(isSelected == nil ? "Opens this transaction." : "Adds or removes this transaction from the total.")

      // While selecting it does nothing, so the checkbox has its room.
      if isSelected == nil {
        statusControl
      }
    }
    .padding(.leading, 16)
    .padding(.trailing, isSelected == nil ? 8 : 16)
    .padding(.vertical, 10)
    .background(followUpWash(claim))
    .flagRail(Theme.flagColour(named: transaction.flagColor))
    .contentShape(Rectangle())
  }

  /// One wash a row: an estimate's amber, else a spend to claim's blue.
  private func followUpWash(_ claim: MemoClaim?) -> Color {
    if transaction.isToConfirm {
      return Theme.toConfirmWash.opacity(0.45)
    }
    return claim == .toClaim ? Theme.toClaimWash : .clear
  }

  private var payeeDisplay: String {
    if let payee = transaction.payeeName, !payee.isEmpty {
      return payee
    }
    return transaction.transferAccountID != nil ? "Transfer" : "(No payee)"
  }

  @ViewBuilder
  private var syncGlyph: some View {
    switch syncStatus {
    case nil:
      EmptyView()
    case .sending?, .waitingForConnection?:
      Image(systemName: "icloud.and.arrow.up")
        .font(.caption2)
        .foregroundStyle(.tertiary)
        .accessibilityLabel("Not sent yet")
    case .rejected?:
      Image(systemName: "exclamationmark.icloud")
        .font(.caption2)
        .foregroundStyle(Theme.outflow)
        .accessibilityLabel("The server refused this change")
    }
  }

  private var detailLine: String {
    let category: String
    if transaction.isSplit {
      category = "Split (\(transaction.subtransactions.count))"
    } else if let name = transaction.categoryName {
      category = name
    } else if transaction.transferAccountID != nil {
      category = "Transfer"
    } else {
      category = "Uncategorised"
    }
    if showsAccount {
      return "\(category) · \(transaction.accountName)"
    }
    return category
  }

  @ViewBuilder
  private var statusControl: some View {
    let status = transaction.registerStatus
    switch status.tap {
    case nil:
      statusIcon(status)
        .accessibilityLabel(statusAccessibilityLabel(status))
    case .approve, .toggleCleared:
      statusIcon(status)
        .contentShape(Rectangle())
        .onTapGesture {
          if !isBusy {
            onChangeStatus()
          }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(statusAccessibilityLabel(status))
        .accessibilityHint("Double tap to change this transaction’s status.")
    }
  }

  private func statusIcon(_ status: RegisterStatus) -> some View {
    statusGlyph(status)
      .frame(width: 44, height: 44)
  }

  /// One Image across states, so approving or clearing morphs the symbol
  /// in place instead of swapping views.
  private func statusGlyph(_ status: RegisterStatus) -> some View {
    let glyph: (name: String, font: Font, style: AnyShapeStyle) = switch status {
    case .new:
      ("circle.fill", .title3, AnyShapeStyle(Theme.newStatus))
    case .uncleared:
      ("checkmark.circle", .title3, AnyShapeStyle(.tertiary))
    case .cleared:
      ("checkmark.circle.fill", .title3, AnyShapeStyle(Theme.inflow))
    case .reconciled:
      ("lock.fill", .caption, AnyShapeStyle(Theme.inflow))
    }
    return Image(systemName: glyph.name)
      .font(glyph.font)
      .foregroundStyle(glyph.style)
      .contentTransition(.symbolEffect(.replace))
      .animation(Theme.Motion.standard, value: glyph.name)
  }

  private func statusAccessibilityLabel(_ status: RegisterStatus) -> String {
    switch status {
    case .new:
      return "Approve \(payeeDisplay)"
    case .uncleared:
      return "Mark \(payeeDisplay) cleared"
    case .cleared:
      return "Mark \(payeeDisplay) uncleared"
    case .reconciled:
      return "Reconciled"
    }
  }
}

/// The List's side inset: the dated rows' card and the balance above it.
private enum RegisterCard {
  static let inset: CGFloat = 16
}

private extension View {
  /// The card fill is drawn on the row, not as the list row background, so
  /// the clip rounds the flag rail with it; `closesCard` rounds the bottom.
  func registerRowChrome(closesCard: Bool = false) -> some View {
    let shape = UnevenRoundedRectangle(
      bottomLeadingRadius: closesCard ? Theme.Radius.card : 0,
      bottomTrailingRadius: closesCard ? Theme.Radius.card : 0,
      style: .continuous
    )
    return background(Theme.card)
      .clipShape(shape)
      .contentShape(shape)
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
  }
}

// MARK: UIKit list (behind `RegisterCollectionList.switchKey`)

extension RegisterView {
  /// Accessibility text sizes keep the SwiftUI list, whose rows stack.
  fileprivate var usesUIKitList: Bool {
    uikitListSwitch && !mastheadTypeSize.isAccessibilitySize
  }

  /// The UIKit list also draws the bar, except while selecting and in the
  /// approval inbox, whose bars SwiftUI keeps.
  fileprivate var usesUIKitBar: Bool {
    usesUIKitList && selection == nil && !showingUnapprovedQueue
  }

  fileprivate func uikitBar(_ counts: RegisterFilterCounts) -> RegisterBarItems {
    var bar = RegisterBarItems()
    if let account = scopedAccount {
      bar.accountTitle = isNarrow ? account.name : "\(account.displayIcon) \(account.name)"
      bar.openAccount = { editingAccount = account }
    }
    bar.showsSelect = horizontalSizeClass == .regular
    bar.select = { startSelecting() }
    bar.showsSearch = !showsSearch
    bar.search = {
      showsSearch = true
      isSearchPresented = true
    }
    let filters = showsRegisterFilterMenu(counts)
    if let account = scopedAccount {
      bar.menuLabel = "Actions for \(account.name)"
      bar.menuHint = accountOverflowHint(account, counts: counts)
    } else {
      bar.menuLabel = "Register actions"
      if scope != .unapproved, !model.accounts.isEmpty {
        bar.menuHint = filters ? "Filters, select, and reconcile." : "Select and reconcile."
      } else {
        bar.menuHint = filters ? "Filters and select." : "Select transactions."
      }
    }
    bar.menu = { uikitOverflowMenu(counts) }
    return bar
  }

  /// `registerOverflowMenu`, item for item.
  private func uikitOverflowMenu(_ counts: RegisterFilterCounts) -> [UIMenuElement] {
    func action(_ title: String, _ image: String, attributes: UIMenuElement.Attributes = [], _ run: @escaping () -> Void) -> UIAction {
      UIAction(title: title, image: UIImage(systemName: image), attributes: attributes) { _ in run() }
    }
    let select = action("Select Transactions", "checklist") { startSelecting() }
    let filters = showsRegisterFilterMenu(counts) ? uikitFilterItems(counts) : []
    var groups: [[UIMenuElement]] = [[select]]
    if let account = scopedAccount {
      var accountItems: [UIMenuElement] = [action("Edit Account", "pencil") { editingAccount = account }]
      if !account.closed {
        let favourite = model.isAccountFavourite(account.id)
        accountItems.append(action(favourite ? "Remove from Favourites" : "Add to Favourites", favourite ? "star.slash" : "star") {
          model.toggleAccountFavourite(account.id)
        })
      }
      accountItems.append(action("Groups…", "folder") { membershipsAccount = account })
      groups.append(accountItems)
      if !filters.isEmpty { groups.append(filters) }
      groups.append([action("Reconcile", "checkmark.circle") { isShowingReconciliation = true }])
    } else if scope != .unapproved, !model.accounts.isEmpty {
      if !filters.isEmpty { groups.append(filters) }
      groups.append([action("Reconcile", "checkmark.circle") { isShowingReconciliation = true }])
    } else if !filters.isEmpty {
      groups.append(filters)
    }
    return groups.map { UIMenu(options: .displayInline, children: $0) }
  }

  /// The filter toggles, which keep the menu open like the SwiftUI ones.
  private func uikitFilterItems(_ counts: RegisterFilterCounts) -> [UIMenuElement] {
    func toggle(_ title: String, _ image: String, _ binding: Binding<Bool>) -> UIAction {
      UIAction(title: title, image: UIImage(systemName: image), attributes: .keepsMenuPresented, state: binding.wrappedValue ? .on : .off) { action in
        action.state = action.state == .on ? .off : .on
        withAnimation(Theme.Motion.standard) { binding.wrappedValue.toggle() }
      }
    }
    var items: [UIMenuElement] = []
    if scope != .unapproved, counts.unapproved > 0 || unapprovedOnly {
      items.append(toggle(reviewNewMenuTitle(counts.unapproved), "tray", $unapprovedOnly))
    }
    if counts.uncleared > 0 || unclearedOnly {
      items.append(toggle(unclearedMenuTitle(counts.uncleared), "circle", $unclearedOnly))
    }
    if counts.uncategorised > 0 || uncategorisedOnly {
      items.append(toggle(uncategorisedMenuTitle(counts.uncategorised), "tag.slash", $uncategorisedOnly))
    }
    if counts.toConfirm > 0 || toConfirmOnly {
      items.append(toggle(toConfirmMenuTitle(counts.toConfirm), "circle.dashed", $toConfirmOnly))
    }
    if counts.toClaim > 0 || toClaimOnly {
      items.append(toggle(toClaimMenuTitle(counts.toClaim), "doc.text", $toClaimOnly))
    }
    return items
  }

  /// SwiftUI content for a hosted cell. A hosting configuration does not
  /// inherit this view's environment, so the model and chrome go in here.
  private func hosted(_ id: String, _ content: some View) -> (id: String, row: RegisterListModel.Row) {
    (id, .hosted(AnyView(VStack(spacing: 0) { content }.environment(model).environment(chrome))))
  }

  fileprivate func uikitListModel(_ snapshot: RegisterSnapshot, ledger: [Transaction], prefetchRowID: String?) -> RegisterListModel {
    var list = RegisterListModel()
    if scopedAccount != nil {
      list.blocks.append(.init(id: "balance", rows: [hosted("balance", workingBalanceSection(ledger: ledger))]))
    }
    let showsLoading = ledger.isEmpty && model.ledgerPhase != .loaded
    if showsLoading || (scope != .unapproved && activeRegisterFilterSummary != nil) || (isNarrowed && snapshot.transactionCount > 0) {
      list.blocks.append(.init(id: "filters", rows: [hosted("filters", loadingOrFilterSections(snapshot, ledgerIsEmpty: ledger.isEmpty))]))
    }
    if !showingUnapprovedQueue, (showsScheduledFailure && snapshot.disclosureDateSections.isEmpty) || snapshot.scheduledDisclosureCount > 0 {
      list.blocks.append(.init(id: "scheduled", rows: [hosted("scheduled", scheduledDisclosureHeader(snapshot))]))
    }
    if showsScheduledDays(snapshot) {
      for section in snapshot.disclosureDateSections {
        list.blocks.append(uikitDateBlock("u-\(section.date)", section, isFirst: false, isLast: false))
      }
    }
    for section in snapshot.currentDateSections {
      list.blocks.append(uikitDateBlock(
        "d-\(section.date)", section,
        isFirst: section.id == snapshot.currentDateSections.first?.id,
        isLast: section.id == snapshot.currentDateSections.last?.id
      ))
    }
    list.blocks.append(.init(id: "tail", rows: [hosted("tail", Group {
      searchCoverageSection(snapshot)
      emptyRegisterSection(snapshot)
      olderTransactionsErrorSection
      loadOlderTransactionsSection(snapshot)
    }
    // The List's default row margins, which a hosted cell does not add.
    .padding(.vertical, 11))]))
    return list
  }

  /// One day as `dateSection` lays it out: pending, transactions, schedules.
  private func uikitDateBlock(_ id: String, _ section: RegisterSnapshot.DateSection, isFirst: Bool, isLast: Bool) -> RegisterListModel.Block {
    let lastScheduleID = isLast ? section.schedules.last?.id : nil
    let lastTransactionID = isLast && section.schedules.isEmpty ? section.transactions.last?.id : nil
    let lastPendingID = isLast && section.schedules.isEmpty && section.transactions.isEmpty ? section.pending.last?.id : nil
    var rows: [(id: String, row: RegisterListModel.Row)] = []
    for row in section.pending {
      rows.append(hosted("p-\(row.id)", PendingTransactionRow(
        row: row,
        showsAccount: showsAccount,
        currencyFormat: model.currencyFormat,
        onRejectedTap: { pendingRowAction = row }
      )
      .registerRowChrome(closesCard: row.id == lastPendingID)))
    }
    for transaction in section.transactions {
      let values = RegisterRowValues(
        transaction: transaction,
        showsAccount: showsAccount,
        currencyFormat: model.currencyFormat,
        syncStatus: model.syncStatus(forTransactionID: transaction.id),
        isSelected: selection.map { $0[transaction.id] != nil },
        closesCard: transaction.id == lastTransactionID
      )
      rows.append((transaction.id, .transaction(values, transaction)))
    }
    for schedule in section.schedules {
      let content = AnyView(VStack(spacing: 0) {
        scheduleRow(schedule, showsNextDate: false, closesCard: schedule.id == lastScheduleID)
      }.environment(model).environment(chrome))
      let edit: (() -> UISwipeActionsConfiguration?)? = selection == nil ? {
        UISwipeActionsConfiguration(actions: [swipeAction("Edit", nil, .gray) { editingSchedule = schedule }])
      } : nil
      rows.append(("s-\(schedule.id)-\(section.date)", .hosted(content, trailingSwipe: edit)))
    }
    return .init(id: id, date: section.date, roundsHeaderTop: isFirst, rows: rows)
  }

  fileprivate func uikitListActions(prefetchRowID: String?, tracksSky: Bool) -> RegisterListActions {
    var actions = RegisterListActions()
    actions.open = { transaction in
      if selection != nil {
        toggleSelection(transaction)
      } else {
        editingTransaction = transaction
      }
    }
    actions.changeStatus = { changeStatus($0) }
    actions.leadingSwipe = { uikitLeadingSwipe($0) }
    actions.trailingSwipe = { transaction in
      guard selection == nil else { return nil }
      return UISwipeActionsConfiguration(actions: [
        swipeAction("Delete", "trash", Theme.cancellation) { transactionPendingDeletion = transaction },
      ])
    }
    actions.menu = { uikitMenu($0) }
    actions.prefetchRowID = prefetchRowID
    actions.loadOlderAhead = { loadOlderAhead(from: $0) }
    // Only the sunrise reads the offset; writing it on every scroll step
    // otherwise relaid the whole register.
    if tracksSky {
      actions.scrolled = { [mastheadMetrics] value in
        mastheadMetrics.topInset = value.x
        mastheadMetrics.offset = value.y
      }
    }
    return actions
  }

  /// The same leading swipes as the SwiftUI row: the status circle's action,
  /// then Confirm for an estimate.
  private func uikitLeadingSwipe(_ transaction: Transaction) -> UISwipeActionsConfiguration? {
    guard selection == nil else { return nil }
    var actions: [UIContextualAction] = []
    switch transaction.registerStatus {
    case .new:
      actions.append(swipeAction("Approve", "checkmark", Theme.newStatus) { approve(transaction) })
    case .uncleared:
      actions.append(swipeAction("Clear", "checkmark", Theme.inflow) { toggleCleared(transaction) })
    case .cleared:
      actions.append(swipeAction("Unclear", "arrow.uturn.backward", .gray) { toggleCleared(transaction) })
    case .reconciled:
      break
    }
    if transaction.isToConfirm {
      actions.append(swipeAction("Confirm", "checkmark.seal", Theme.toConfirm) { confirmAmount(transaction) })
    }
    return actions.isEmpty ? nil : UISwipeActionsConfiguration(actions: actions)
  }

  private func swipeAction(_ title: String, _ image: String?, _ tint: Color, _ run: @escaping () -> Void) -> UIContextualAction {
    let action = UIContextualAction(style: .normal, title: title) { _, _, done in
      run()
      done(true)
    }
    action.image = image.flatMap { UIImage(systemName: $0) }
    action.backgroundColor = UIColor(tint)
    return action
  }

  /// The SwiftUI row's context menu, item for item.
  private func uikitMenu(_ transaction: Transaction) -> UIMenu? {
    guard selection == nil else { return nil }
    var middle: [UIMenuElement] = []
    if !transaction.approved {
      middle.append(UIAction(title: "Approve", image: UIImage(systemName: "checkmark")) { _ in approve(transaction) })
    }
    if transaction.isToConfirm {
      middle.append(UIAction(title: "Confirm Amount", image: UIImage(systemName: "checkmark.seal")) { _ in confirmAmount(transaction) })
    }
    middle.append(UIAction(title: "Edit", image: UIImage(systemName: "pencil")) { _ in editingTransaction = transaction })
    middle.append(UIAction(title: "Duplicate for Today", image: UIImage(systemName: "plus.square.on.square")) { _ in
      model.presentCapture(
        CaptureRequest(
          kind: .draft(TransactionDraft(duplicating: transaction)),
          connectionFingerprint: model.settings.connectionFingerprint,
          origin: .presetDraft
        )
      )
    })
    middle.append(UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
      transactionPendingDeletion = transaction
    })
    return UIMenu(children: [
      UIMenu(options: .displayInline, children: [
        UIAction(title: "Select", image: UIImage(systemName: "checkmark.circle")) { _ in startSelecting(with: transaction) },
      ]),
      UIMenu(options: .displayInline, children: middle),
    ])
  }
}
