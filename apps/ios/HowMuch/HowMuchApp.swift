import SwiftUI
import UIKit

@main
struct HowMuchApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @State private var model: AppModel

  init() {
    let model = AppModel()
    _model = State(initialValue: model)
    // A background refresh can launch the app without ever building a view.
    IntakeBackgroundRefresh.shared.model = model
  }

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(model)
        .task { CardType.assertBundled() }
        .tint(Theme.accent)
    }
  }
}

@MainActor
enum QuickAction {
  static let addExpenseType = "sg.soon.howmuch.add-expense"

  static func register() {
    UIApplication.shared.shortcutItems = [
      UIApplicationShortcutItem(
        type: addExpenseType,
        localizedTitle: "Add Expense",
        localizedSubtitle: nil,
        icon: UIApplicationShortcutIcon(type: .add),
        userInfo: nil
      )
    ]
  }

  static func enqueueBlankCapture() {
    CaptureRouter.shared.enqueue(
      CaptureRequest(kind: .blank, connectionFingerprint: nil, origin: .homeScreenShortcut)
    )
  }

  static func enqueueInboxCapture() {
    CaptureRouter.shared.enqueue(
      CaptureRequest(kind: .inbox, connectionFingerprint: nil, origin: .inbox)
    )
  }

  static var hasConversationInboxEntries: Bool {
    let store = InboxStore.shared
    let conversationEntry: (InboxItem) -> Bool = { !$0.isIntakeJobSource }
    return store.hasReadyInboxItems(matching: conversationEntry)
      || store.hasReadingItems(matching: conversationEntry)
  }

  static func handleOpenURL(_ url: URL) {
    // `howmuch://inbox` opens the conversation only for App Intent entries.
    // Otherwise the root view opens the Inbox list.
    if HowMuchDeepLink.parse(url) == .inbox, hasConversationInboxEntries {
      enqueueInboxCapture()
    }
  }
}

/// A hardware-keyboard command with no control on screen. The key is
/// ignored while the window presents a sheet, alert or other modal, so it
/// never acts on a screen the user cannot see.
private struct KeyCommand: ViewModifier {
  let title: String
  let key: KeyEquivalent
  let action: () -> Void

  func body(content: Content) -> some View {
    content.background {
      Button(title) {
        guard !Self.windowPresentsModal else { return }
        action()
      }
      .keyboardShortcut(key, modifiers: .command)
      .opacity(0)
      .frame(width: 0, height: 0)
      .accessibilityHidden(true)
    }
  }

  private static var windowPresentsModal: Bool {
    let keyWindow = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .first(where: \.isKeyWindow)
    return keyWindow?.rootViewController?.presentedViewController != nil
  }
}

extension View {
  func keyCommand(_ title: String, key: KeyEquivalent, action: @escaping () -> Void) -> some View {
    modifier(KeyCommand(title: title, key: key, action: action))
  }
}

enum HowMuchDeepLink: Equatable {
  case launch
  /// `howmuch://inbox`
  case inbox
  /// `howmuch://inbox/{jobID}`, from an Inbox notification.
  case inboxBatch(UUID)

  static func parse(_ url: URL) -> HowMuchDeepLink? {
    guard url.scheme?.lowercased() == "howmuch" else {
      return nil
    }
    let host = (url.host ?? "").lowercased()
    let path = url.path.split(separator: "/").map(String.init)
    if host == "inbox" {
      return path.first.flatMap { UUID(uuidString: $0) }.map { HowMuchDeepLink.inboxBatch($0) } ?? .inbox
    }
    if path.first?.lowercased() == "inbox" {
      return path.dropFirst().first.flatMap { UUID(uuidString: $0) }.map { HowMuchDeepLink.inboxBatch($0) } ?? .inbox
    }
    return .launch
  }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    QuickAction.register()
    PrivacyCover.shared.start()
    IntakeNotifier.shared.activate()
    IntakeBackgroundRefresh.shared.register()
    return true
  }

  func application(
    _ application: UIApplication,
    configurationForConnecting connectingSceneSession: UISceneSession,
    options: UIScene.ConnectionOptions
  ) -> UISceneConfiguration {
    let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
    configuration.delegateClass = QuickActionSceneDelegate.self
    return configuration
  }
}

final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
    if connectionOptions.shortcutItem?.type == QuickAction.addExpenseType {
      QuickAction.enqueueBlankCapture()
    }
    for context in connectionOptions.urlContexts {
      QuickAction.handleOpenURL(context.url)
    }
  }

  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    for context in URLContexts {
      QuickAction.handleOpenURL(context.url)
    }
  }

  func windowScene(
    _ windowScene: UIWindowScene,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) {
    guard shortcutItem.type == QuickAction.addExpenseType else {
      completionHandler(false)
      return
    }
    QuickAction.enqueueBlankCapture()
    completionHandler(true)
  }
}

private struct RootView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.verticalSizeClass) private var verticalSizeClass
  @State private var chrome = RootChromeState()
  @SceneStorage("howmuch.root.navigation") private var savedNavigation = ""
  @State private var didRestoreNavigation = false

  var body: some View {
    @Bindable var model = model
    @Bindable var capture = CaptureRouter.shared
    @Bindable var chrome = chrome
    @Bindable var workspace = CaptureWorkspace.shared
    @Bindable var cardReminders = CardPaymentNotifier.shared

    RootTabView(chrome: chrome, usesSidebar: usesSidebar, workspace: workspace)
      // ⌘N is the Add tab: the same form, filed against the visible register.
      .keyCommand(CompactRootBar.action.title, key: "n") {
        guard !model.isShowingWelcome else { return }
        model.presentManualTransaction(origin: model.addTransactionsOrigin())
      }
      // Registers in other tabs and under pushed screens stay alive, so the
      // root holds ⌘F for the one on screen. It stays mounted and enabled: a
      // shortcut removed or disabled, then restored, stopped firing.
      .keyCommand("Search Transactions", key: "f") {
        chrome.registerSearch?()
      }
      .onChange(of: usesSidebar, initial: true) { _, sidebar in
      if sidebar {
        chrome.adoptSidebarLayout()
      } else {
        chrome.adoptCompactLayout()
      }
    }
    .onChange(of: chrome.captureSurface, initial: true) { _, surface in
      model.activeCaptureSurface = surface
    }
    .overlay(alignment: .bottom) {
      if usesSidebar {
        RootSaveToastOverlay(
          bottomPadding: RootChrome.toastBottomPadding(usesSidebar: usesSidebar)
        )
      }
    }
    .sensoryFeedback(trigger: model.lastSaveMessage) { _, newValue in
      switch newValue?.kind {
      case .failure:
        return .error
      case .success:
        return .success
      case nil:
        return nil
      }
    }
    .task(id: model.launchRefreshTaskID) {
      // Local mode: finish any starter categories and enter due schedules
      // first, so the launch refresh shows them.
      await model.completeStarterCategories()
      await model.runLocalScheduledTransactions(refreshAfter: false)
      await model.refreshAll()
    }
    .overlay {
      if model.isShowingWelcome {
        WelcomeView()
          .accessibilityAddTraits(.isModal)
          .transition(.opacity)
      }
    }
    .animation(.default, value: model.isShowingWelcome)
    .sheet(isPresented: $model.isShowingSettings) {
      SettingsView(settings: model.settings) { nextSettings in
        await model.applySettings(nextSettings)
      }
      .environment(model)
      .interactiveDismissDisabled(!model.settings.isAuthenticated || model.isConnectingToServer)
      .blocksCapturePresentation()
    }
    .sheet(item: $capture.presented) { request in
      CaptureIntakeHost(request: request)
        .id(request.id)
    }
    .sheet(item: $cardReminders.presentedSheet) { route in
      Group {
        switch route {
        case .schedule(let request):
          CardPaymentScheduleSheet(accountID: request.accountID, statementDate: request.statementDate)
        case .editSchedule(let scheduleID):
          CardScheduleEditorHost(scheduleID: scheduleID)
        }
      }
      .environment(model)
      .blocksCapturePresentation()
    }
    .onChange(of: cardReminders.pendingAccountID, initial: true) { _, accountID in
      guard let accountID else {
        return
      }
      cardReminders.pendingAccountID = nil
      chrome.showAccount(accountID)
    }
    .onChange(of: currentNavigation) { _, memory in
      if didRestoreNavigation {
        savedNavigation = memory?.encoded ?? ""
      }
    }
    .onAppear {
      restoreNavigation()
      consumePendingCapture()
      enqueueInboxIfNeeded(force: false)
      ScreenshotOfferController.shared.startIfNeeded()
    }
    .onChange(of: capture.pending?.id) { _, _ in
      consumePendingCapture()
    }
    .onChange(of: capture.blockingSheetCount) { _, _ in
      consumePendingCapture()
    }
    .onChange(of: IntakeNotifier.shared.pendingRoute, initial: true) { _, route in
      guard let route else {
        return
      }
      IntakeNotifier.shared.pendingRoute = nil
      chrome.showIntake(route)
    }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active {
        if model.settings.isAuthenticated {
          IntakeNotifier.shared.refreshBadge()
          if !IntakeCoordinator.shared.jobs.isEmpty {
            // First shares read in the background could not ask; ask now if still unasked.
            IntakeNotifier.shared.askIfNeeded()
          }
        }
        drainIntakeInbox()
        enqueueInboxIfNeeded(force: false)
        consumePendingCapture()
        ScreenshotOfferController.shared.startIfNeeded()
        Task { await model.runLocalScheduledTransactions() }
        model.sceneDidBecomeActive()
        Task { await model.cardPaymentsSceneDidBecomeActive() }
      } else if phase == .background {
        CaptureWorkspace.shared.persistCurrentIfNeeded()
        IntakeBackgroundRefresh.shared.appDidEnterBackground()
      }
    }
    .onChange(of: model.settings.isAuthenticated) { _, isAuthenticated in
      if !isAuthenticated {
        IntakeCoordinator.shared.cancelDrain()
        IntakeNotifier.shared.clearAll()
        CardPaymentNotifier.shared.clearAll()
        capture.dropForSignOut()
      } else {
        drainIntakeInbox()
        enqueueInboxIfNeeded(force: false)
        consumePendingCapture()
      }
    }
    .onOpenURL { url in
      switch HowMuchDeepLink.parse(url) {
      case .inboxBatch(let id):
        drainIntakeInbox()
        IntakeNotifier.shared.pendingRoute = IntakeCoordinator.shared.job(id) != nil ? .batch(id) : .list
      case .inbox:
        drainIntakeInbox()
        if QuickAction.hasConversationInboxEntries {
          enqueueInboxIfNeeded(force: true)
        } else {
          IntakeNotifier.shared.pendingRoute = .list
        }
      case .launch, nil:
        break
      }
    }
    .environment(chrome)
  }

  private var usesSidebar: Bool {
    RootChrome.usesSidebar(
      horizontalSizeClass: horizontalSizeClass,
      verticalSizeClass: verticalSizeClass
    )
  }

  private var currentNavigation: RootNavigationMemory? {
    guard model.settings.isAuthenticated else {
      return nil
    }
    return RootNavigationMemory(
      scope: model.settings.connectionFingerprint,
      tab: chrome.restorableTab,
      barTab: chrome.compactBarTab,
      accountID: chrome.restorableAccountID
    )
  }

  /// Reopens this window's last tab and register once per launch. Another
  /// connection or plan starts at Accounts, and so does a launch from the Add
  /// Expense shortcut; notification and link routes win over the restore.
  private func restoreNavigation() {
    guard !didRestoreNavigation else {
      return
    }
    didRestoreNavigation = true
    guard model.settings.isAuthenticated,
      CaptureRouter.shared.pending == nil,
      let memory = RootNavigationMemory(encoded: savedNavigation),
      memory.scope == model.settings.connectionFingerprint
    else {
      return
    }
    chrome.restore(memory, usesSidebar: usesSidebar)
  }

  private func consumePendingCapture() {
    CaptureRouter.shared.consume(
      isAuthenticated: model.settings.isAuthenticated,
      currentFingerprint: model.settings.connectionFingerprint
    )
  }

  private func drainIntakeInbox() {
    IntakeCoordinator.shared.drain(model: model)
  }

  /// Opens the conversation flow for App Intent and clipboard entries only.
  /// Share-sheet entries are `IntakeCoordinator`'s and never open this sheet.
  private func enqueueInboxIfNeeded(force: Bool) {
    guard model.settings.isAuthenticated else {
      return
    }
    let store = InboxStore.shared
    let conversationEntry: (InboxItem) -> Bool = { !$0.isIntakeJobSource }
    if force {
      // The deep link also opens for a share, which needs no sheet.
      guard store.hasReadyInboxItems(matching: conversationEntry)
        || store.hasReadingItems(matching: conversationEntry) else {
        return
      }
      model.presentCapture(
        CaptureRequest(
          kind: .inbox,
          connectionFingerprint: model.settings.connectionFingerprint,
          origin: .inbox
        )
      )
      return
    }
    if store.hasReadyInboxItems(matching: conversationEntry) {
      model.presentCapture(
        CaptureRequest(
          kind: .inbox,
          connectionFingerprint: model.settings.connectionFingerprint,
          origin: .inbox
        )
      )
      return
    }
    if CaptureRouter.shared.presented == nil, store.hasReadingItems(matching: conversationEntry) {
      model.presentCapture(
        CaptureRequest(
          kind: .inbox,
          connectionFingerprint: model.settings.connectionFingerprint,
          origin: .inbox
        )
      )
    }
  }
}

struct CaptureIntakeHost: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  let request: CaptureRequest
  private let workspace: CaptureWorkspace
  @State private var session: CaptureSession?
  @State private var manualDraft: TransactionDraft?
  @State private var claimedInboxIDs: [UUID] = []
  @State private var isReadingInbox = false
  @State private var admissionError: String?
  @State private var needsAccount = false
  @State private var isCreatingAccount = false
  @State private var didAdmit = false

  init(request: CaptureRequest, workspace: CaptureWorkspace = .shared) {
    self.request = request
    self.workspace = workspace
  }

  var body: some View {
    Group {
      if !didAdmit, needsAccount {
        // Admitting would open a form whose account picker is empty.
        AddAccountFirstView(
          description: request.kind == .inbox
            ? "Every transaction belongs to an account. Add one and your shared items will be ready to record."
            : "Every transaction belongs to an account. Add one to start recording.",
          onCreated: { _ in
            // The new account is the only open one, so admission selects it.
            needsAccount = false
            Task { await admitWhenReady() }
          },
          onAddingChanged: { isCreatingAccount = $0 }
        ) {
          Button("Cancel") { dismiss() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
      } else if !didAdmit {
        admissionPlaceholder
      } else if let manualDraft {
        TransactionFormView(draft: manualDraft, isEditing: false, allowsDeletion: false)
      } else if isReadingInbox {
        InboxReadingView(
          preferredAccountID: session?.selectedAccountID,
          onResolved: applyInboxDrafts,
          onAttachments: { attachments in
            for incoming in attachments {
              if session?.attachments.contains(where: { $0.id == incoming.id }) == true {
                session?.updateAttachment(incoming)
              } else {
                session?.addAttachment(incoming)
              }
            }
          },
          onClaimed: { claimedInboxIDs = $0 },
          onNote: { session?.appendUserMessage($0) },
          onNotice: { session?.appendAssistantMessage($0) }
        )
      } else if let session {
        AddTransactionsView(session: session, workspace: workspace)
      } else {
        Theme.canvas
      }
    }
    .presentationDetents([.large])
    // An account added elsewhere (the web, another device) arrives with a
    // refresh; the prompt must not outlive it. Its own sheet hands over through
    // onCreated instead, so it is left alone while open.
    .onChange(of: CaptureAdmissionGate.hasUsableAccount(model.accounts)) { _, usable in
      guard usable, needsAccount, !isCreatingAccount else { return }
      needsAccount = false
      Task { await admitWhenReady() }
    }
    .task(id: request.id) {
      claimedInboxIDs = []
      didAdmit = false
      needsAccount = false
      await admitWhenReady()
    }
    .onDisappear {
      workspace.persistCurrentIfNeeded()
      if CaptureRouter.shared.presented == nil {
        InboxStore.shared.discardReading(ids: claimedInboxIDs)
        claimedInboxIDs = []
      }
    }
  }

  @ViewBuilder
  private var admissionPlaceholder: some View {
    VStack(spacing: 16) {
      if let admissionError {
        Text(admissionError)
          .font(.subheadline)
          .foregroundStyle(Theme.uncategorised)
          .multilineTextAlignment(.center)
        Button("Try again") {
          Task { await admitWhenReady(explicitRetry: true) }
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.accent)
        Button("Continue without accounts") {
          admitSession()
        }
        .font(.subheadline.weight(.semibold))
      } else {
        ProgressView()
        Text("Loading accounts…")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
    }
    .padding(24)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Theme.canvas)
  }

  private func admitWhenReady(explicitRetry: Bool = false) async {
    admissionError = nil
    if CaptureAdmissionGate.shouldRefreshReference(phase: model.referencePhase, explicitRetry: explicitRetry) {
      // Only this path joins a run already in flight: it is a read of state
      // another path is already loading. A caller that just changed server
      // state (an import, a settings save) starts a fresh run instead.
      await model.refreshAll(joinInFlight: true)
    }
    // `refreshAll(joinInFlight: true)` joins the launch refresh when one is in
    // flight, so this wait only covers reference loads another path owns.
    waiting: while true {
      switch CaptureAdmissionGate.referenceWait(
        referencePhase: model.referencePhase,
        isRefreshingAll: model.isRefreshingAll
      ) {
      case .admit:
        break waiting
      case .stalled:
        guard !Task.isCancelled else {
          return
        }
        admissionError = CaptureAdmissionGate.stalledMessage
        return
      case .wait:
        try? await Task.sleep(for: .milliseconds(50))
        if Task.isCancelled {
          return
        }
      }
    }
    if Task.isCancelled {
      return
    }
    if let message = CaptureAdmissionGate.blockingError(
      referencePhase: model.referencePhase,
      hasAccounts: !model.accounts.isEmpty
    ) {
      admissionError = message
      return
    }
    if CaptureAdmissionGate.needsAccount(referencePhase: model.referencePhase, accounts: model.accounts) {
      needsAccount = true
      return
    }
    guard CaptureRouter.shared.presented?.id == request.id else {
      return
    }
    let scopeKey = model.settings.viewPrefsScopeKey
    workspace.activate(scopeKey: scopeKey)
    guard CaptureAdmissionGate.shouldAdmitAfterRefresh(
      request: request,
      presented: CaptureRouter.shared.presented,
      isCancelled: Task.isCancelled,
      settingsScopeKey: scopeKey,
      workspaceScopeKey: workspace.activeScopeKey
    ) else {
      return
    }
    admitSession()
  }

  private func admitSession() {
    if case .manual(var draft) = request.kind {
      // A manual form never admits/replaces a conversation session. Preserve
      // explicit shortcut accounts; unresolved or closed picks need a choice.
      if !draft.accountID.isEmpty || request.origin == .presetDraft {
        if !model.openAccounts.contains(where: { $0.id == draft.accountID }) {
          draft.accountID = ""
        }
      } else {
        draft.accountID = CaptureAccountContext.resolve(
          origin: request.origin,
          openAccounts: model.openAccounts,
          lastUsedAccountID: model.lastUsedOpenAccountID
        ).selectedAccountID ?? ""
      }
      if draft.accountID == draft.transferAccountID {
        draft.accountID = ""
      }
      manualDraft = draft
      didAdmit = true
      admissionError = nil
      return
    }
    let admitted = workspace.admit(
      request: request,
      scopeKey: model.settings.viewPrefsScopeKey,
      openAccounts: model.openAccounts,
      lastUsedAccountID: model.lastUsedOpenAccountID,
      focusedRegisterAccountID: request.origin.ignoresVisibleRegister
        ? nil
        : model.visibleRegisterAccountID
    )
    session = admitted
    didAdmit = true
    admissionError = nil
    isReadingInbox = {
      if case .inbox = request.kind {
        return admitted.drafts.isEmpty && admitted.attachments.isEmpty
      }
      return false
    }()
  }

  private func applyInboxDrafts(_ drafts: [SlipMappedDraft]) {
    guard let session else {
      CaptureRouter.shared.presented = nil
      return
    }
    isReadingInbox = false
    session.claimedInboxIDs = claimedInboxIDs
    if drafts.isEmpty, session.drafts.isEmpty {
      session.recordFailedTurn("I could not read a spend from that share. Nothing was saved.")
      return
    }
    session.replaceDrafts(drafts.map { CaptureDraftItem(mapped: $0) })
    session.ownUnownedDrafts(as: "Added from a share")
    workspace.persistCurrentIfNeeded()
  }
}
