import Accessibility
import SwiftUI

struct AmountKeypadEngine: Equatable {
  enum Op: Equatable {
    case add
    case subtract
  }

  private var entry = 0
  private var accumulator: Int?
  private var pendingOp: Op?
  /// False right after an operator, before the second operand is typed.
  private var isTypingEntry = true
  /// The stored amount the keypad opened with, returned unchanged by
  /// `commitValue()` until a key is pressed: a memo edit must never rewrite
  /// the amount, whatever its size or precision.
  private var seed: Int?
  /// The plan currency's smallest unit, from the last digit typed.
  private var unit = 10

  private static let cap = MoneyCodec.typedAmountCap

  /// What the amount header shows; matches a desk calculator's display.
  var display: Int {
    isTypingEntry ? entry : (accumulator ?? entry)
  }

  mutating func setValue(_ milliunits: Int) {
    // A stored amount can pass the keypad's cap (a dong balance) and must
    // round-trip untouched; only past what the server stores is it clamped,
    // which keeps the next digit or operator from overflowing.
    entry = min(max(0, milliunits), MoneyCodec.storableAmountCap)
    seed = max(0, milliunits)
    accumulator = nil
    pendingOp = nil
    isTypingEntry = true
  }

  /// Milliunits in the plan currency's smallest unit: 10 for cents, 1,000
  /// for a currency without a minor unit such as the yen.
  private static func digitUnit(fractionDigits: Int) -> Int {
    switch min(max(fractionDigits, 0), 3) {
    case 0: return 1_000
    case 1: return 100
    case 2: return 10
    default: return 1
    }
  }

  /// Digits shift in from the right in the plan currency's smallest unit.
  mutating func tapDigit(_ digit: Int, fractionDigits: Int = 2) {
    seed = nil
    if !isTypingEntry {
      entry = 0
      isTypingEntry = true
    }
    unit = Self.digitUnit(fractionDigits: fractionDigits)
    let next = entry * 10 + digit * unit
    // A whole number of the currency's smallest unit: no fractional yen.
    entry = min(next, Self.cap - Self.cap % unit)
  }

  mutating func tapBackspace(fractionDigits: Int = 2) {
    seed = nil
    if !isTypingEntry {
      cancelPendingOperation()
    }
    let unit = Self.digitUnit(fractionDigits: fractionDigits)
    entry = (entry / (unit * 10)) * unit
  }

  mutating func tapClear() {
    setValue(0)
  }

  mutating func tapOperator(_ op: Op) {
    seed = nil
    if isTypingEntry, accumulator != nil {
      evaluate()
    }
    accumulator = accumulator ?? entry
    pendingOp = op
    isTypingEntry = false
  }

  mutating func tapEquals() {
    if isTypingEntry {
      evaluate()
    } else {
      cancelPendingOperation()
    }
  }

  /// Resolves any pending arithmetic and returns the final value.
  mutating func commitValue() -> Int {
    if let seed {
      return seed
    }
    tapEquals()
    return entry
  }

  /// The value commitValue() would produce, without mutating state — so a
  /// key's label and its action can agree before the commit happens.
  var committedValue: Int {
    var copy = self
    return copy.commitValue()
  }

  var hasPendingArithmetic: Bool {
    pendingOp != nil
  }

  private mutating func evaluate() {
    guard let acc = accumulator, let op = pendingOp else {
      return
    }
    // Operands may be a stored amount past the typing cap (a dong balance),
    // so the result stops where the server does, in whole minor units.
    let result = op == .add ? acc + entry : acc - entry
    let limit = MoneyCodec.storableAmountCap - MoneyCodec.storableAmountCap % unit
    entry = min(max(0, result), limit)
    accumulator = nil
    pendingOp = nil
    isTypingEntry = true
  }

  private mutating func cancelPendingOperation() {
    entry = accumulator ?? entry
    accumulator = nil
    pendingOp = nil
    isTypingEntry = true
  }
}

@MainActor
final class CaptureFormCommitHook {
  var keypad = AmountKeypadEngine()
  var hasPendingArithmetic: Bool { keypad.hasPendingArithmetic }

  @discardableResult
  func commit() -> Int {
    keypad.commitValue()
  }
}

/// Edit sheet for an existing transaction.
struct TransactionEditorSheet: View {
  let transaction: Transaction

  var body: some View {
    TransactionFormView(
      draft: TransactionDraft(transaction: transaction),
      isEditing: true,
      allowsDeletion: true
    )
  }
}

enum KeypadPrimaryAction {
  case done
  case next
  case save

  var title: String {
    switch self {
    case .done:
      return "done"
    case .next:
      return "next"
    case .save:
      return "save"
    }
  }
}

/// Accessibility identifiers for Add/Edit transaction card rows. Snapshot
/// tests measure these so empty and filled states can share one height.
enum TransactionFormRowID {
  static let payee = "transaction-form.row.payee"
  static let category = "transaction-form.row.category"
  static let account = "transaction-form.row.account"
  static let date = "transaction-form.row.date"
  static let flag = "transaction-form.row.flag"
  static let memo = "transaction-form.row.memo"
  static let split = "transaction-form.row.split"
  static let cleared = "transaction-form.row.cleared"
  static let followUp = "transaction-form.row.follow-up"
}

struct TransactionFormView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var draft: TransactionDraft
  @State private var keypad: AmountKeypadEngine
  @State private var isKeypadVisible: Bool
  @State private var errorMessage: String?
  @State private var isConfirmingDelete = false
  /// Set when turning Cleared on also turned To confirm off.
  @State private var confirmationDroppedByClearing = false
  /// Looked up when Delete is tapped, not in the alert's message builder, which
  /// runs with every body pass (each keypad tap included).
  @State private var deleteDetail: String?
  @State private var isConfirmingEdit = false
  @State private var isConfirmingSplitRemoval = false
  @State private var isAutoAdvancingToPayee = false
  @State private var hasCommitted = false
  @State private var accountCandidates: [SlipCandidate] = []
  @State private var categoryCandidates: [SlipCandidate] = []
  @State private var showAccountPrompt = false
  @State private var showCategoryPrompt = false
  @State private var isShowingDate = false
  /// Set on Date & Schedule: saving also schedules the transaction to repeat.
  @State private var repeatFrequency: ScheduleFrequency = .never
  @State private var isSavingSchedule = false
  @State private var rewardCards: [CreditCard] = []
  /// Set once the user picks (or clears) the category or flag; the payee's
  /// history fills only fields the user has not chosen.
  @State private var chosenCategory: Bool
  @State private var chosenFlag: Bool
  /// Memo (and any later non-amount text field) — not the amount header, which
  /// owns CalculatorKeypad rather than the system keyboard.
  @FocusState private var isTextInputFocused: Bool
  private let isEditing: Bool
  private let allowsDeletion: Bool
  private let chrome: TransactionFormChrome
  private let onPersist: ((TransactionDraft) -> Void)?
  private let commitHook: CaptureFormCommitHook?

  // Plain stored properties before @State, assigned as wrapped values: the
  // shape the SDK 27 @State macro migration expects.
  init(
    draft: TransactionDraft,
    isEditing: Bool,
    allowsDeletion: Bool = true,
    chrome: TransactionFormChrome = .standalone,
    onPersist: ((TransactionDraft) -> Void)? = nil,
    commitHook: CaptureFormCommitHook? = nil
  ) {
    self.isEditing = isEditing
    self.allowsDeletion = allowsDeletion
    self.chrome = chrome
    self.onPersist = onPersist
    self.commitHook = commitHook
    var engine = AmountKeypadEngine()
    engine.setValue(draft.amountMagnitudeMilli)
    self.draft = draft
    self.chosenCategory = draft.isCopy == true
    self.chosenFlag = draft.isCopy == true
    self.keypad = engine
    // A duplicate arrives with its amount prefilled; opening the keypad over
    // it would just cost taps on the way to Save.
    self.isKeypadVisible = !isEditing && draft.amountMagnitudeMilli == 0
  }

  /// Hosts the form and collapses CalculatorKeypad when the memo takes focus.
  var body: some View {
    wrappedForm {
      VStack(spacing: 0) {
        ScrollViewReader { proxy in
        ScrollView {
          VStack(spacing: 14) {
            amountHeader
            detailCard
            splitCard

            if isEditing && allowsDeletion {
              Button(role: .destructive) {
                deleteDetail = deleteConfirmationDetail
                isConfirmingDelete = true
              } label: {
                Text("Delete Transaction")
                  .foregroundStyle(Theme.cancellation)
                  .frame(maxWidth: .infinity)
                  .padding(.vertical, 13)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.cardRow)
              .cardSurface()
            }

            if let errorMessage {
              Text(errorMessage)
                .font(.footnote)
                .foregroundStyle(Theme.outflow)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let problem = model.connectionProblem {
              Label(problem, systemImage: "wifi.exclamationmark")
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
          }
          .padding(16)
        }
        .scrollDismissesKeyboard(.immediately)
        // In landscape the keypad leaves a short form, so keep the typed
        // amount in view whenever the keypad is up and the form resizes.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in
          if isKeypadVisible {
            proxy.scrollTo(amountScrollID, anchor: .bottom)
          }
        }
        }

        if isKeypadVisible {
          CalculatorKeypad(
            engine: $keypad,
            primaryAction: keypadPrimaryAction,
            onPrimary: {
              // The first tap hides the keypad synchronously, so a fast
              // double-tap cannot run the action (and a save) twice.
              guard isKeypadVisible else {
                return
              }
              let action = keypadPrimaryAction
              draft.amountMagnitudeMilli = keypad.commitValue()
              withAnimation(Theme.Motion.standard) {
                isKeypadVisible = false
              }
              switch action {
              case .done:
                break
              case .next:
                isAutoAdvancingToPayee = true
              case .save:
                save()
              }
            },
            onKey: announceKeypadAmount
          )
          .transition(.move(edge: .bottom))
        }
      }
      .background(Theme.canvas)
      .navigationDestination(isPresented: $isAutoAdvancingToPayee) {
        payeePicker
      }
      .navigationDestination(isPresented: $isShowingDate) {
        if canSchedule {
          DateScheduleView(date: $draft.date, frequency: $repeatFrequency)
        } else {
          DateFieldView(date: $draft.date)
        }
      }
      .navigationTitle(formTitle)
      .navigationBarTitleDisplayMode(.inline)
      .toolbarBackground(Theme.canvas, for: .navigationBar)
      .toolbarBackground(.visible, for: .navigationBar)
      .toolbar {
        if showsStandaloneChrome {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
              dismiss()
            }
            .tint(Theme.accent)
          }
        } else if chrome == .sessionEditor {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") {
              dismiss()
            }
            .tint(Theme.accent)
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("Done") {
              if let message = splitValidationMessage {
                errorMessage = message
                return
              }
              draft.amountMagnitudeMilli = keypad.commitValue()
              onPersist?(draft)
              dismiss()
            }
            .tint(Theme.accent)
          }
        }
      }
      // Save floats over the form with no bar behind it. The inset still
      // lets the last row scroll clear of the button.
      .safeAreaInset(edge: .bottom, spacing: 0) {
        if showsStandaloneChrome, !isKeypadVisible {
          HStack {
            Spacer()
            saveButton
          }
          .padding(.horizontal, 20)
          .padding(.top, 8)
          .padding(.bottom, 12)
        }
      }
      .binaryConfirm(
        "Delete this transaction?",
        isPresented: $isConfirmingDelete,
        confirm: .destructive("Delete Transaction"),
        message: {
          if let deleteDetail {
            Text(deleteDetail)
          }
        }
      ) {
        deleteTransaction()
      }
      .binaryConfirm(
        "Save transaction changes?",
        isPresented: $isConfirmingEdit,
        confirm: .proceed("Save Changes"),
        message: {
          Text("This transaction or a linked transfer has been reconciled. Its status stays locked, but changing its amount, account, date, or transfer destination can make your next reconciliation inaccurate.")
        }
      ) {
        submitSave()
      }
      .binaryConfirm(
        "Remove split allocations?",
        isPresented: $isConfirmingSplitRemoval,
        confirm: .destructive("Remove Split"),
        message: {
          Text("The split lines will be replaced with their total. Their payees, categories and memos will be removed.")
        }
      ) {
        withAnimation(Theme.Motion.standard) {
          draft.disableSplit()
        }
      }
      .onChange(of: draft.amountMagnitudeMilli) { _, milli in
        // While the keypad is hidden the draft owns the amount, so the
        // keypad follows any change made to it elsewhere.
        if !isKeypadVisible, keypad.display != milli {
          keypad.setValue(milli)
        }
      }
      .onChange(of: keypad) {
        commitHook?.keypad = keypad
        if keypad.hasPendingArithmetic {
          return
        }
        draft.amountMagnitudeMilli = keypad.display
      }
      .onAppear {
        commitHook?.keypad = keypad
      }
      .onChange(of: isTextInputFocused) { _, focused in
        if focused {
          collapseKeypad()
        }
      }
      .task(id: model.settings.planID) {
        rewardCards = []
        if let snapshot = try? await model.apiClient.fetchRewardsTrackerSnapshot(planID: model.settings.planID) {
          rewardCards = snapshot.cards
        }
      }
      .task(id: PayeeSuggestionKey(payeeName: draft.payeeName, accountID: draft.accountID)) {
        await suggestFromPayeeHistory()
      }
      .onChange(of: draft.accountID) { _, _ in
        if !draft.accountID.isEmpty {
          accountCandidates = []
          showAccountPrompt = false
        }
      }
      .onChange(of: draft.categoryID) { _, _ in
        if draft.categoryID != nil {
          categoryCandidates = []
          showCategoryPrompt = false
        }
      }
    }
  }

  @ViewBuilder
  private func wrappedForm(@ViewBuilder content: () -> some View) -> some View {
    if chrome == .standalone {
      NavigationStack {
        content()
      }
    } else {
      content()
    }
  }

  private var showsStandaloneChrome: Bool {
    chrome == .standalone
  }

  /// A new transaction to a known payee takes the category that payee
  /// usually gets and the flag colour it usually gets on this account.
  private func suggestFromPayeeHistory() async {
    let payeeName = draft.payeeName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !isEditing, !payeeName.isEmpty, draft.transferAccountID == nil, !draft.accountID.isEmpty else { return }
    let defaults = await model.payeeDefaults(forPayeeName: payeeName, accountID: draft.accountID)
    guard !Task.isCancelled, draft.transferAccountID == nil else { return }
    if !draft.isSplit, !chosenCategory {
      draft.categoryID = defaults.categoryID
    }
    if !chosenFlag {
      draft.flag = defaults.flag
    }
  }

  /// The flag pickers' binding: a pick is the user's choice.
  private var chosenFlagSelection: Binding<FlagColour> {
    Binding(get: { draft.flag }, set: { draft.flag = $0; chosenFlag = true })
  }

  /// A split parent cannot itself be a transfer, so splits get no Transfers section.
  private var payeePicker: some View {
    PayeePicker(
      selectedPayeeID: draft.payeeID,
      selectedTransferAccountID: draft.transferAccountID,
      accountID: draft.accountID,
      showsRecents: true,
      showsTransfers: !draft.isSplit,
      transferTitle: { account in transferPayee(for: account)?.name ?? "Transfer : \(account.name)" }
    ) { pick in
      switch pick {
      case .noPayee:
        break
      case .newPayee(let name):
        draft.payeeID = nil
        draft.payeeName = name
        draft.transferAccountID = nil
      case .payee(let payee):
        draft.payeeID = payee.id
        draft.payeeName = payee.name
        draft.transferAccountID = nil
      case .transfer(let account):
        let transferPayee = transferPayee(for: account)
        draft.payeeID = transferPayee?.id
        draft.payeeName = transferPayee?.name ?? "Transfer : \(account.name)"
        draft.transferAccountID = account.id
        // Transfers between two budget accounts carry no category.
        if model.accountsBothOnBudget(draft.accountID, account.id) {
          draft.categoryID = nil
        }
      }
    }
  }

  private func transferPayee(for account: Account) -> Payee? {
    model.payees.first { $0.transferAccountId == account.id && $0.deleted != true }
  }

  private var formTitle: String {
    switch chrome {
    case .sessionEditor:
      return "Edit draft"
    case .standalone:
      return isEditing ? "Transaction" : "Add Transaction"
    }
  }

  /// A fresh capture without a payee flows straight to the payee picker; a
  /// draft that is ready to go saves outright; otherwise just collapse.
  /// Judged on the committed value, so the label always matches what the tap
  /// will do once any pending arithmetic resolves.
  private var keypadPrimaryAction: KeypadPrimaryAction {
    guard !draft.accountID.isEmpty, keypad.committedValue > 0 else {
      return .done
    }
    if chrome == .sessionEditor {
      return .done
    }
    if !isEditing, !draft.isSplit, !hasPayee {
      return .next
    }
    return .save
  }

  private var hasPayee: Bool {
    draft.payeeID != nil || !draft.payeeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private let amountScrollID = "amount"

  /// Amount tap resigns memo focus and shows CalculatorKeypad again.
  private var amountHeader: some View {
    VStack(spacing: 10) {
      directionToggle
        .opacity(draft.isSplit ? 0 : 1)
        .allowsHitTesting(!draft.isSplit)
        .accessibilityHidden(draft.isSplit)

      Button {
        guard !draft.isSplit else {
          return
        }
        isTextInputFocused = false
        withAnimation(Theme.Motion.standard) {
          isKeypadVisible = true
        }
      } label: {
        Text(amountDisplay)
          .font(.system(size: 40, weight: .bold))
          .monospacedDigit()
          .foregroundStyle(displayedSignedAmount < 0 ? Theme.outflow : Theme.textPrimary)
          .lineLimit(1)
          .minimumScaleFactor(0.5)
          // No numeric roll here: cents-shift entry moves every digit on
          // every keypad tap, so typed input must update instantly.
      }
      .buttonStyle(.plain)
      .id(amountScrollID)
      .accessibilityLabel("Amount")
      .accessibilityValue(amountDisplay)
      // A split's total is not typed here, so it reads as text, not a button.
      .accessibilityRemoveTraits(draft.isSplit ? .isButton : [])
      .accessibilityHint(draft.isSplit ? "The total of the split lines." : isKeypadVisible ? "" : "Opens the keypad.")
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 8)
    .padding(.horizontal, 12)
    .background(
      showsInflowHeader ? Theme.lime : Color.clear,
      in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
    )
    .animation(Theme.Motion.standard, value: showsInflowHeader)
    .sensoryFeedback(.selection, trigger: draft.direction)
  }

  private var showsInflowHeader: Bool {
    displayedSignedAmount > 0 || (!draft.isSplit && draft.direction == .inflow)
  }

  /// Signed milliunits shown in the amount header.
  private var displayedSignedAmount: Int {
    if draft.isSplit {
      return draft.signedMilliunits
    }
    let magnitude = isKeypadVisible ? keypad.display : draft.amountMagnitudeMilli
    return draft.direction == .outflow ? -magnitude : magnitude
  }

  /// VoiceOver hears the key, not the header, so each key reads the amount
  /// back. Unsigned: an outflow's minus sign would make the Plus key sound
  /// like Minus, and the direction toggle already says which way it goes.
  private func announceKeypadAmount() {
    let text = MoneyCodec.displayString(for: keypad.display, currencyFormat: model.currencyFormat)
    AccessibilityNotification.Announcement(text).post()
  }

  private var amountDisplay: String {
    let signed = displayedSignedAmount
    let text = MoneyCodec.displayString(for: signed, currencyFormat: model.currencyFormat)
    if !draft.isSplit, draft.direction == .outflow, signed == 0 {
      return "−\(text)"
    }
    return text
  }

  /// At accessibility sizes "Outflow" no longer fits half the width, so the
  /// two choices stack and each gets the full width at full size.
  private var directionToggle: some View {
    let isStacked = dynamicTypeSize.isAccessibilitySize
    let layout = isStacked
      ? AnyLayout(VStackLayout(spacing: 0))
      : AnyLayout(HStackLayout(spacing: 0))
    return layout {
      directionSegment(.outflow, isStacked: isStacked)
      directionSegment(.inflow, isStacked: isStacked)
    }
    .padding(3)
    .background(
      draft.direction == .inflow ? Theme.limeDeep : Theme.surfaceMuted,
      in: directionShape(isStacked: isStacked, inset: 0)
    )
    .padding(.horizontal, isStacked ? 0 : 32)
  }

  /// A capsule side by side; stacked, a capsule's radius would clip the
  /// rows, so the track and its fill use matching rounded rectangles.
  private func directionShape(isStacked: Bool, inset: CGFloat) -> AnyShape {
    isStacked
      ? AnyShape(RoundedRectangle(cornerRadius: Theme.Radius.card - inset, style: .continuous))
      : AnyShape(Capsule())
  }

  private func directionSegment(_ direction: EntryDirection, isStacked: Bool) -> some View {
    let isSelected = draft.direction == direction
    return Button {
      withAnimation(Theme.Motion.standard) {
        draft.direction = direction
      }
    } label: {
      Text(direction.title)
        .font(.subheadline.weight(.semibold))
        .lineLimit(isStacked ? nil : 1)
        .minimumScaleFactor(isStacked ? 1 : 0.5)
        .multilineTextAlignment(.center)
        .foregroundStyle(Theme.textPrimary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .padding(.horizontal, isStacked ? 12 : 0)
        .background(
          isSelected ? AnyShapeStyle(Theme.card) : AnyShapeStyle(Color.clear),
          in: directionShape(isStacked: isStacked, inset: 3)
        )
        .contentShape(directionShape(isStacked: isStacked, inset: 3))
    }
    .buttonStyle(.plain)
    // The chosen side is shown only by its fill, so VoiceOver needs the trait.
    .accessibilityAddTraits(isSelected ? .isSelected : [])
  }

  private var detailCard: some View {
    VStack(spacing: 0) {
      if draft.isSplit {
        DisclosureValueRow(
          icon: "person.crop.circle",
          caption: "Payee",
          value: "Set on each split line",
          placeholder: "",
          rowIdentifier: TransactionFormRowID.payee,
          valueColor: Theme.rowSecondary
        )
      } else {
        NavigationLink {
          payeePicker
        } label: {
          DisclosureValueRow(
            icon: "person.crop.circle",
            caption: "Payee",
            value: draft.payeeName,
            placeholder: "Choose Payee",
            rowIdentifier: TransactionFormRowID.payee,
            valueColor: Theme.rowSecondary
          )
        }
        .buttonStyle(.plain)
      }
      CardDivider()

      categoryRow
      CardDivider()

      NavigationLink {
        AccountPickerView(
          selectedAccountID: draft.accountID,
          // A split line transferring to this account pins the parent
          // elsewhere; the server rejects the self-transfer anyway.
          disabledAccountIDs: Set(draft.subtransactions.compactMap(\.transferAccountID))
        ) { account in
          assignPickedAccount(account.id)
        }
      } label: {
        DisclosureValueRow(
          icon: "building.columns",
          caption: "Account",
          value: model.account(withID: draft.accountID)?.name,
          placeholder: "Choose Account",
          rowIdentifier: TransactionFormRowID.account,
          valueColor: Theme.rowSecondary
        )
      }
      .buttonStyle(.plain)
      if showAccountPrompt {
        ambiguousRail(
          prompt: "Which account?",
          candidates: accountCandidates
        ) { candidate in
          assignPickedAccount(candidate.id)
        }
      }
      CardDivider()

      Button {
        collapseKeypad()
        isShowingDate = true
      } label: {
        if canSchedule {
          scheduleDateRow
        } else {
          DisclosureValueRow(
            icon: "calendar",
            caption: "Date",
            value: LedgerDate.friendlyString(fromISO: draft.date.isoDateString),
            placeholder: "Date",
            rowIdentifier: TransactionFormRowID.date,
            valueColor: Theme.rowSecondary
          )
        }
      }
      .buttonStyle(.plain)
      CardDivider()

      flagRow
      CardDivider()
      memoRow
    }
    .cardSurface()
  }

  @ViewBuilder
  private var categoryRow: some View {
    if draft.isSplit {
      DisclosureValueRow(
        icon: "tray.full",
        caption: "Category",
        value: "Split (\(draft.subtransactions.count))",
        placeholder: "",
        rowIdentifier: TransactionFormRowID.category,
        valueColor: Theme.rowSecondary
      )
    } else if hidesCategory {
      DisclosureValueRow(
        icon: "tray.full",
        caption: "Category",
        value: "Transfer",
        placeholder: "Choose Category",
        showsChevron: false,
        appliesCardMetrics: true,
        rowIdentifier: TransactionFormRowID.category,
        valueColor: Theme.rowSecondary
      )
    } else {
      NavigationLink {
        CategoryPicker(selectedCategoryID: draft.categoryID) { draft.categoryID = $0?.id; chosenCategory = true }
      } label: {
        DisclosureValueRow(
          icon: "tray.full",
          caption: "Category",
          value: model.categoryName(forID: draft.categoryID),
          placeholder: "Choose Category",
          rowIdentifier: TransactionFormRowID.category,
          valueColor: Theme.rowSecondary
        )
      }
      .buttonStyle(.plain)
      if showCategoryPrompt {
        ambiguousRail(
          prompt: "Which category?",
          candidates: categoryCandidates
        ) { candidate in
          draft.categoryID = candidate.id
          chosenCategory = true
          categoryCandidates = []
          showCategoryPrompt = false
        }
      }
    }
  }

  /// An existing transaction opened on its own can be repeated from Date &
  /// Schedule. New captures and drafts inside a capture session cannot.
  private var canSchedule: Bool {
    draft.id != nil && chrome == .standalone && onPersist == nil
  }

  /// The longer caption leaves less room than Date had, so on a narrow phone
  /// the weekday goes before the date is cut off, and the repeat sits on a
  /// line of its own.
  private var scheduleDateRow: some View {
    let isoDay = draft.date.isoDateString
    let layout = dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
      : AnyLayout(HStackLayout(spacing: 8))
    return FormCardRow(
      icon: repeatFrequency == .never ? "calendar" : "calendar.badge.clock",
      rowIdentifier: TransactionFormRowID.date
    ) {
      HStack(spacing: 8) {
        layout {
          Text("Date & Schedule")
            .foregroundStyle(Theme.textPrimary)
            .layoutPriority(1)
          if !dynamicTypeSize.isAccessibilitySize {
            Spacer(minLength: 8)
          }
          VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
            ViewThatFits(in: .horizontal) {
              Text(LedgerDate.friendlyString(fromISO: isoDay)).fixedSize()
              Text(LedgerDate.shortDateString(fromISO: isoDay)).fixedSize()
              Text(LedgerDate.shortDateString(fromISO: isoDay))
            }
            .foregroundStyle(Theme.rowSecondary)
            if repeatFrequency != .never {
              Text(repeatFrequency.title)
                .font(.footnote)
                .foregroundStyle(Theme.accent)
            }
          }
          .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: "chevron.right")
          .font(.footnote.weight(.semibold))
          .foregroundStyle(.tertiary)
      }
    }
  }

  private var hidesCategory: Bool {
    draft.isTransfer && model.accountsBothOnBudget(draft.accountID, draft.transferAccountID)
  }

  private func assignPickedAccount(_ accountID: String) {
    SlipAccountPick.apply(accountID, to: &draft)
    accountCandidates = []
    showAccountPrompt = false
  }

  private func collapseKeypad() {
    // Hidden means already committed: every hide path commits first, so
    // recommitting would overwrite amounts the draft changed elsewhere,
    // such as a split total recomputed by disableSplit.
    guard isKeypadVisible else {
      return
    }
    draft.amountMagnitudeMilli = keypad.commitValue()
    var transaction = SwiftUI.Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      isKeypadVisible = false
    }
  }

  private func ambiguousRail(
    prompt: String,
    candidates: [SlipCandidate],
    onPick: @escaping (SlipCandidate) -> Void
  ) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(prompt)
        .font(.footnote)
        .foregroundStyle(Theme.uncategorised)
      if !candidates.isEmpty {
        WrappingHStack(spacing: 8) {
          ForEach(candidates) { candidate in
            Button {
              onPick(candidate)
            } label: {
              FilterChip(label: candidate.name, showsChevron: false)
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
    .padding(.leading, Theme.FormRow.dividerLeading)
    .padding(.trailing, Theme.FormRow.horizontalPadding)
    .padding(.vertical, 8)
  }

  private var splitCard: some View {
    VStack(spacing: 0) {
      splitToggleRow
      if draft.isSplit {
        CardDivider()
        splitAllocations
      }
      CardDivider()
      clearedRow
      CardDivider()
      followUpRow
    }
    .cardSurface()
    .onChange(of: draft.isCleared) { wasCleared, isCleared in
      // Clearing means the amount was checked against the statement. Turning
      // Cleared back off before saving puts the marker back. A row that was
      // already cleared with the marker kept it on purpose.
      let loadedUncleared = (draft.loadedCleared ?? .uncleared) == .uncleared
      if isCleared, !wasCleared, loadedUncleared, draft.needsConfirmation {
        draft.needsConfirmation = false
        confirmationDroppedByClearing = true
      } else if !isCleared, wasCleared, confirmationDroppedByClearing {
        draft.needsConfirmation = true
        confirmationDroppedByClearing = false
      }
    }
  }

  /// Two independent follow-ups as chips, both stored on the row. A claimed
  /// row shows the day; turning To claim on files it to claim again.
  private var followUpRow: some View {
    FormCardRow(
      icon: draft.needsConfirmation ? "circle.dashed.inset.filled" : "circle.dashed",
      iconColor: draft.needsConfirmation ? Theme.toConfirm : Color.secondary,
      rowIdentifier: TransactionFormRowID.followUp
    ) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 8) {
          Text("Follow-up")
            .foregroundStyle(Theme.textPrimary)
            .fixedSize()
          Spacer(minLength: 8)
          followUpChips
        }
        VStack(alignment: .leading, spacing: 8) {
          Text("Follow-up")
            .foregroundStyle(Theme.textPrimary)
          followUpChips
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }

  private var followUpChips: some View {
    let layout = dynamicTypeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
      : AnyLayout(HStackLayout(spacing: 8))
    return layout {
      FollowUpChip(
        title: "To confirm",
        glyph: .text("≈"),
        tint: Theme.toConfirm,
        isOn: Binding(
          get: { draft.needsConfirmation },
          set: {
            draft.needsConfirmation = $0
            confirmationDroppedByClearing = false
          }
        )
      )
      .accessibilityHint("Marks the amount as an estimate to check against the statement.")
      FollowUpChip(
        title: "To claim",
        glyph: .symbol("doc.text"),
        tint: Theme.toClaim,
        isOn: Binding(
          get: { draft.isToClaim },
          set: { draft.isToClaim = $0 }
        )
      )
      .accessibilityHint("Marks a spend to claim back. The claims tool lists it until it is claimed.")
      if draft.claimStatus == MemoClaim.claimed.rawValue {
        Text(Self.claimedLabel(draft.claimedOn))
          .font(.footnote)
          .foregroundStyle(.secondary)
          .fixedSize()
      }
    }
  }

  /// "Claimed 2 Jan 2026", or "Claimed" when the day is not known.
  static func claimedLabel(_ isoDay: String?) -> String {
    guard let isoDay, let day = Date(isoDateString: isoDay) else {
      return "Claimed"
    }
    return "Claimed \(day.formatted(.dateTime.day().month(.abbreviated).year()))"
  }

  private var splitToggleRow: some View {
    FormCardRow(
      icon: draft.isSplit ? "square.split.1x2.fill" : "square.split.1x2",
      rowIdentifier: TransactionFormRowID.split
    ) {
      Toggle("Split transaction", isOn: Binding(
        get: { draft.isSplit },
        set: setSplit
      ))
      .tint(Theme.accent)
      .foregroundStyle(Theme.textPrimary)
    }
    .accessibilityElement(children: .combine)
  }

  private var splitAllocations: some View {
    VStack(spacing: 0) {
      ForEach(draft.subtransactions.indices, id: \.self) { index in
        NavigationLink {
          TransactionSplitLineEditor(
            line: $draft.subtransactions[index],
            parentAccountID: draft.accountID,
            canRemove: draft.subtransactions.count > 2,
            onRemove: { removeSplitLine(at: index) }
          )
        } label: {
          HStack(spacing: Theme.FormRow.iconSpacing) {
            Image(systemName: draft.subtransactions[index].transferAccountID != nil ? "arrow.left.arrow.right" : "tray.full")
              .foregroundStyle(.secondary)
              .frame(width: Theme.FormRow.iconColumn)
            VStack(alignment: .leading, spacing: 2) {
              Text(splitLineTitle(draft.subtransactions[index]))
                .foregroundStyle(Theme.textPrimary)
              if let memo = draft.subtransactions[index].memo.trimmedNil {
                Text(memo)
                  .font(.footnote)
                  .foregroundStyle(.secondary)
              }
            }
            Spacer()
            Text(splitLineAmountLabel(draft.subtransactions[index]))
              .monospacedDigit()
              .foregroundStyle((draft.subtransactions[index].amount ?? 0) < 0 ? Theme.outflow : Theme.textPrimary)
            Image(systemName: "chevron.right")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(.tertiary)
          }
          .padding(.horizontal, Theme.FormRow.horizontalPadding)
          .padding(.vertical, 10)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if index < draft.subtransactions.count - 1 {
          CardDivider()
        }
      }

      CardDivider()
      Button {
        draft.subtransactions.append(TransactionSubtransactionDraft())
      } label: {
        Label("Add Split Line", systemImage: "plus")
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, Theme.FormRow.horizontalPadding)
          .padding(.vertical, 11)
          .frame(minHeight: 44)
          .contentShape(Rectangle())
      }
      CardDivider()
      VStack(alignment: .leading, spacing: 4) {
        Text("Split total: \(MoneyCodec.displayString(for: draft.signedMilliunits, currencyFormat: model.currencyFormat))")
          .font(.footnote.weight(.semibold))
        Text("Enter a signed amount on every line. Transfers pair with the selected account when saved.")
          .font(.footnote)
          .foregroundStyle(Theme.rowSecondary)
        if let message = splitValidationMessage {
          Text(message)
            .font(.footnote)
            .foregroundStyle(Theme.outflow)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.FormRow.horizontalPadding)
        .padding(.vertical, 10)
    }
  }

  private func splitLineTitle(_ line: TransactionSubtransactionDraft) -> String {
    if let transferAccountID = line.transferAccountID {
      return model.account(withID: transferAccountID)?.name ?? "Transfer"
    }
    if let category = model.categoryName(forID: line.categoryID) {
      return category
    }
    if let payee = line.payeeName.trimmedNil {
      return payee
    }
    return "Uncategorised"
  }

  /// Split lines checked against the plan currency's decimal places.
  private var splitValidationMessage: String? {
    draft.splitValidationMessage(decimalDigits: model.currencyFormat?.decimalDigits)
  }

  private var canSave: Bool {
    draft.canSave && splitValidationMessage == nil
  }

  private func splitLineAmountLabel(_ line: TransactionSubtransactionDraft) -> String {
    guard let amount = line.amount(decimalDigits: model.currencyFormat?.decimalDigits) else { return "Enter amount" }
    return MoneyCodec.displayString(for: amount, currencyFormat: model.currencyFormat)
  }

  private func setSplit(_ shouldSplit: Bool) {
    if shouldSplit {
      // Splitting seeds line 1 from the draft amount, so commit the keypad
      // first; it also stops the keypad sitting over the split editor with
      // keys that do nothing there.
      collapseKeypad()
      withAnimation(Theme.Motion.standard) {
        draft.enableSplit()
      }
    } else if draft.isSplit {
      isConfirmingSplitRemoval = true
    }
  }

  private func removeSplitLine(at index: Int) {
    guard draft.subtransactions.count > 2, draft.subtransactions.indices.contains(index) else {
      return
    }
    draft.subtransactions.remove(at: index)
  }

  private var rewardCard: CreditCard? {
    rewardCards.first(where: { $0.ynabAccountId == draft.accountID })
  }

  private var flagNames: [RewardFlagColour: String] {
    rewardCard.map(RewardCardDraft.colourNames(from:)) ?? [:]
  }

  /// Flag sits with the details card, directly under Date.
  private var flagRow: some View {
    Menu {
      let menu = RewardCardDraft.flagMenu(for: rewardCard)
      // An inline picker flattens sections and dividers, so each group is its
      // own picker on the same binding; the menu separates them natively.
      Picker("Flag", selection: chosenFlagSelection) {
        ForEach(menu.named) { flag in
          Text(flagNames[RewardFlagColour(ledgerColour: flag)] ?? flag.title).tag(flag)
        }
      }
      .pickerStyle(.inline)
      Picker("Flag", selection: chosenFlagSelection) {
        ForEach(menu.colourOnly) { flag in
          Text(flag.title).tag(flag)
        }
      }
      .pickerStyle(.inline)
    } label: {
      FormCardRow(
        icon: draft.flag == .none ? "flag" : "flag.fill",
        iconColor: Theme.flagColour(named: draft.flag.rawValue) ?? .secondary,
        rowIdentifier: TransactionFormRowID.flag
      ) {
        let layout = dynamicTypeSize.isAccessibilitySize
          ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
          : AnyLayout(HStackLayout(spacing: 8))
        layout {
          Text("Flag")
            .foregroundStyle(Theme.textPrimary)
            .fixedSize()
          // The native picker's label can wrap without reporting its full
          // height. Own the label so available width and row growth agree.
          HStack(spacing: 8) {
            Text(flagNames[RewardFlagColour(ledgerColour: draft.flag)] ?? draft.flag.title)
              .foregroundStyle(.secondary)
              .multilineTextAlignment(dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
              .fixedSize(horizontal: false, vertical: true)
              .frame(maxWidth: .infinity, alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing)
            Image(systemName: "chevron.up.chevron.down")
              .font(.caption)
              .foregroundStyle(.secondary)
              .accessibilityHidden(true)
          }
        }
      }
    }
    .buttonStyle(.plain)
  }

  private var memoRow: some View {
    FormCardRow(
      icon: "note.text",
      iconColor: .secondary,
      alignment: .top,
      rowIdentifier: TransactionFormRowID.memo
    ) {
      TextField("Enter a memo…", text: $draft.memo,
        prompt: Text("Enter a memo…").foregroundStyle(Theme.rowSecondary), axis: .vertical)
        .lineLimit(1 ... 3)
        .foregroundStyle(Theme.textPrimary)
        .focused($isTextInputFocused)
        // The prompt is spoken only while the field is empty; once a memo
        // is typed, VoiceOver would read it with nothing to say what it is.
        .accessibilityLabel("Memo")
    }
  }

  /// Same Cleared switch as a new capture. Reconciled rows stay locked — the
  /// API will not accept an uncleared write after reconciliation.
  private var clearedRow: some View {
    FormCardRow(
      icon: draft.wasReconciled ? "lock.fill" : draft.isCleared ? "c.circle.fill" : "c.circle",
      iconColor: draft.isCleared ? Theme.inflow : Color.secondary,
      rowIdentifier: TransactionFormRowID.cleared
    ) {
      if draft.wasReconciled {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: Theme.FormRow.iconSpacing) {
            Text("Cleared")
              .foregroundStyle(Theme.textPrimary)
              .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 8)
            Text("Reconciled")
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: true, vertical: false)
            Toggle("Cleared", isOn: .constant(true))
              .labelsHidden()
              .disabled(true)
              .tint(Theme.inflow)
          }
          VStack(alignment: .leading, spacing: 8) {
            Text("Cleared")
              .foregroundStyle(Theme.textPrimary)
            Text("Reconciled")
              .foregroundStyle(.secondary)
            Toggle("Cleared", isOn: .constant(true))
              .labelsHidden()
              .disabled(true)
              .tint(Theme.inflow)
              .frame(maxWidth: .infinity, alignment: .trailing)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      } else {
        Toggle("Cleared", isOn: $draft.isCleared)
          .tint(Theme.inflow)
          .foregroundStyle(Theme.textPrimary)
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityValue(draft.wasReconciled ? "Reconciled" : (draft.isCleared ? "On" : "Off"))
    .accessibilityHint(draft.wasReconciled ? "Reconciled transactions stay locked." : "Marks this transaction cleared when on.")
  }

  private var deleteConfirmationDetail: String? {
    guard let id = draft.id,
          let transaction = model.transactions.first(where: { $0.id == id })
            ?? model.unapprovedTransactions.first(where: { $0.id == id }) else {
      return nil
    }
    return transaction.deleteConfirmationDetail(
      linkedReconciled: model.hasReconciledLinkedTransfer(ids: transaction.linkedTransferIDs)
    )
  }

  private var saveButton: some View {
    Button(action: save) {
      HStack(spacing: 8) {
        Image(systemName: "checkmark.circle.fill")
        Text("Save")
          .fontWeight(.semibold)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
    }
    .buttonStyle(.glassProminent)
    .tint(Theme.accent)
    .disabled(!canSave || hasCommitted || isSavingSchedule)
  }

  private func save() {
    guard !hasCommitted else {
      return
    }
    guard splitValidationMessage == nil else {
      errorMessage = splitValidationMessage
      return
    }
    draft.amountMagnitudeMilli = keypad.commitValue()
    if hidesCategory {
      draft.categoryID = nil
    }
    if draft.needsEditWarning(linkedReconciled: model.hasReconciledLinkedTransfer(ids: draft.linkedTransferIDs)) {
      isConfirmingEdit = true
      return
    }
    submitSave()
  }

  private func submitSave() {
    guard !hasCommitted else {
      return
    }
    errorMessage = nil
    do {
      if let onPersist {
        onPersist(draft)
        hasCommitted = true
        dismiss()
        return
      }
      if canSchedule, repeatFrequency != .never {
        saveWithSchedule()
        return
      }
      try model.commit(draft)
      hasCommitted = true
      dismiss()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  /// The schedule is written first: it needs the server and can be refused,
  /// and the form stays open with the reason. The transaction edit then goes
  /// through the outbox as any other save does.
  private func saveWithSchedule() {
    guard !isSavingSchedule,
          let schedule = ScheduledTransactionDraft(repeating: draft, frequency: repeatFrequency) else {
      return
    }
    let frequency = repeatFrequency
    isSavingSchedule = true
    Task {
      defer { isSavingSchedule = false }
      do {
        var schedule = schedule
        schedule.decimalDigits = model.currencyFormat?.decimalDigits
        // Schedules name their payee by ID. A payee typed by name has no
        // record yet; the server finds or creates one, so occurrences keep it.
        if schedule.payeeID == nil, schedule.transferAccountID == nil, !schedule.isSplit,
           let name = draft.payeeName.trimmedNil {
          let payee = try await model.apiClient.createPayee(planID: model.settings.planID, name: name)
          schedule.payeeID = payee.id
          if model.payee(withID: payee.id) == nil {
            model.payees.append(payee)
          }
        }
        try await model.saveScheduledTransaction(schedule)
        try model.commit(draft)
        hasCommitted = true
        model.showSaveMessage("Saved. Repeats \(frequency.title.lowercased()) from \(LedgerDate.shortDateString(fromISO: schedule.dateNext.isoDateString))")
        dismiss()
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }

  private func deleteTransaction() {
    guard let id = draft.id,
          let transaction = (model.transactions + model.unapprovedTransactions).first(where: { $0.id == id }) else {
      return
    }
    Task {
      do {
        try await model.deleteTransaction(transaction)
        dismiss()
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }
}

/// Editor for one signed allocation. A split transfer is represented by its
/// target account rather than a parent-level transfer payee, which lets the
/// server create and keep the mirrored transaction paired.
private struct TransactionSplitLineEditor: View {
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Binding var line: TransactionSubtransactionDraft
  let parentAccountID: String
  let canRemove: Bool
  let onRemove: () -> Void

  var body: some View {
    Form {
      Section("Amount") {
        TextField("Signed amount", text: $line.amountText)
          .keyboardType(.numbersAndPunctuation)
          .monospacedDigit()
        Text("Use − for spending and + for income. The parent amount is the sum of all lines.")
          .font(.footnote)
          .foregroundStyle(.secondary)
        if line.amount(decimalDigits: model.currencyFormat?.decimalDigits) == nil {
          Text("Enter a valid signed amount.")
            .font(.footnote)
            .foregroundStyle(Theme.outflow)
        }
      }

      Section("Details") {
        NavigationLink {
          PayeePicker(
            selectedPayeeID: line.payeeID,
            selectedTransferAccountID: line.transferAccountID,
            accountID: parentAccountID,
            noPayeeSelected: line.payeeID == nil && line.payeeName.trimmedNil == nil && line.transferAccountID == nil
          ) { pick in
            switch pick {
            case .noPayee:
              line.payeeID = nil
              line.payeeName = ""
              line.transferAccountID = nil
            case .newPayee(let name):
              line.payeeID = nil
              line.payeeName = name
              line.transferAccountID = nil
            case .payee(let payee):
              line.payeeID = payee.id
              line.payeeName = payee.name
              line.transferAccountID = nil
            case .transfer(let account):
              line.payeeID = nil
              line.payeeName = ""
              line.categoryID = nil
              line.transferAccountID = account.id
            }
          }
        } label: {
          splitDisclosureRow(
            icon: "person.crop.circle",
            caption: "Payee",
            value: line.transferAccountID == nil ? line.payeeName.trimmedNil : "Transfer",
            placeholder: "Choose Payee"
          )
        }

        if let transferAccountID = line.transferAccountID {
          splitDisclosureRow(
            icon: "arrow.left.arrow.right",
            caption: "Transfer",
            value: model.account(withID: transferAccountID)?.name ?? "Transfer",
            placeholder: ""
          )
        } else {
          NavigationLink {
            CategoryPicker(selectedCategoryID: line.categoryID) { category in
              line.categoryID = category?.id
              if category != nil {
                line.transferAccountID = nil
              }
            }
          } label: {
            splitDisclosureRow(
              icon: "tray.full",
              caption: "Category",
              value: model.categoryName(forID: line.categoryID),
              placeholder: "Choose Category"
            )
          }
        }

        TextField("Memo", text: $line.memo, axis: .vertical)
          .lineLimit(1 ... 3)
      }

      Section {
        Button("Remove Split Line", role: .destructive) {
          onRemove()
          dismiss()
        }
        .disabled(!canRemove)
      } footer: {
        if !canRemove {
          Text("A split transaction needs at least two lines.")
        }
      }
    }
    .scrollContentBackground(.hidden)
    .background(Theme.canvas)
    .navigationTitle("Split Line")
    .navigationBarTitleDisplayMode(.inline)
  }

  private func splitDisclosureRow(icon: String, caption: String, value: String?, placeholder: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon)
        .foregroundStyle(Theme.accent)
        .frame(width: 24)
      VStack(alignment: .leading, spacing: 2) {
        Text(caption)
          .font(.caption)
          .foregroundStyle(.secondary)
        Text(value ?? placeholder)
          .foregroundStyle(value == nil ? .secondary : Theme.textPrimary)
      }
    }
  }
}

struct CalculatorKeypad: View {
  @Environment(AppModel.self) private var model
  @Binding var engine: AmountKeypadEngine
  let primaryAction: KeypadPrimaryAction
  let onPrimary: () -> Void
  /// Runs after every key but the primary one.
  var onKey: () -> Void = {}

  @State private var digitHapticTrigger = 0
  @State private var symbolHapticTrigger = 0

  var body: some View {
    VStack(spacing: 4) {
      keypadRow {
        digitKey(7); digitKey(8); digitKey(9)
        symbolKey("minus", label: "Minus") { engine.tapOperator(.subtract) }
      }
      keypadRow {
        digitKey(4); digitKey(5); digitKey(6)
        symbolKey("plus", label: "Plus") { engine.tapOperator(.add) }
      }
      keypadRow {
        digitKey(1); digitKey(2); digitKey(3)
        symbolKey("equal", label: "Equals") { engine.tapEquals() }
      }
      keypadRow {
        symbolKey("xmark.circle.fill", label: "Clear", colour: .secondary) { engine.tapClear() }
        digitKey(0)
        symbolKey("delete.left", label: "Delete") { engine.tapBackspace(fractionDigits: fractionDigits) }
        primaryKey
      }
    }
    .padding(10)
    // The panel is glass; the done key stays a solid fill because glass
    // cannot sample other glass.
    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
    .padding(.horizontal, 8)
    .padding(.bottom, 4)
    .sensoryFeedback(.impact(weight: .light), trigger: digitHapticTrigger)
    .sensoryFeedback(.impact(weight: .medium), trigger: symbolHapticTrigger)
  }

  /// The plan currency's decimals, which the amount header draws with.
  private var fractionDigits: Int {
    model.currencyFormat?.decimalDigits ?? 2
  }

  private func keypadRow(@ViewBuilder content: () -> some View) -> some View {
    HStack(spacing: 4) {
      content()
    }
  }

  private func digitKey(_ digit: Int) -> some View {
    key {
      digitHapticTrigger += 1
      engine.tapDigit(digit, fractionDigits: fractionDigits)
    } label: {
      Text("\(digit)")
        .font(.title2.weight(.medium))
        .foregroundStyle(Theme.textPrimary)
    }
  }

  /// `label` is what VoiceOver says: the symbol's own name would read the
  /// clear key as "Close", as though it dismissed the form.
  private func symbolKey(
    _ systemName: String,
    label: String,
    colour: Color = Theme.accent,
    action: @escaping () -> Void
  ) -> some View {
    key {
      symbolHapticTrigger += 1
      action()
    } label: {
      Image(systemName: systemName)
        .font(.title3.weight(.medium))
        .foregroundStyle(colour)
    }
    .accessibilityLabel(label)
  }

  private var primaryKey: some View {
    Button {
      symbolHapticTrigger += 1
      onPrimary()
    } label: {
      Text(primaryAction.title)
        .font(.headline)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .foregroundStyle(.white)
        .contentTransition(.interpolate)
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .animation(Theme.Motion.standard, value: primaryAction.title)
    }
    .buttonStyle(.pressable)
    .frame(maxWidth: .infinity)
  }

  private func key(action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
    Button {
      action()
      onKey()
    } label: {
      label()
        .frame(maxWidth: .infinity)
        .frame(height: 52)
        .contentShape(Rectangle())
    }
    .buttonStyle(KeypadKeyStyle())
  }
}

private struct KeypadKeyStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background {
        RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
          .fill(Theme.textPrimary.opacity(configuration.isPressed ? 0.1 : 0))
      }
      .animation(Theme.Motion.press, value: configuration.isPressed)
  }
}

struct DateFieldView: View {
  @Binding var date: Date
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack {
      PrimedInlineDatePicker(date: $date)
        .padding(.horizontal, 8)
        .cardSurface()
        .padding(16)
        .onChange(of: date) {
          dismiss()
        }
      Spacer()
    }
    .background(Theme.canvas)
    .navigationTitle("Date")
    .navigationBarTitleDisplayMode(.inline)
  }
}

/// Date & Schedule for an existing transaction: the date, and under it how
/// the transaction repeats. Picking a date stays here so Repeat is reachable.
struct DateScheduleView: View {
  @Binding var date: Date
  @Binding var frequency: ScheduleFrequency

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        PrimedInlineDatePicker(date: $date)
          .padding(.horizontal, 8)
          .cardSurface()

        Menu {
          Picker("Repeat", selection: $frequency) {
            ForEach(ScheduleFrequency.allCases) { option in
              Text(option.title).tag(option)
            }
          }
          .pickerStyle(.inline)
        } label: {
          FormCardRow(icon: "repeat", rowIdentifier: "transaction-form.row.repeat") {
            HStack(spacing: 8) {
              Text("Repeat")
                .foregroundStyle(Theme.textPrimary)
                .fixedSize()
              Spacer(minLength: 8)
              Text(frequency.title)
                .foregroundStyle(Theme.rowSecondary)
                .multilineTextAlignment(.trailing)
              Image(systemName: "chevron.up.chevron.down")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
          }
        }
        .buttonStyle(.plain)
        .cardSurface()

        if let summary {
          Text(summary)
            .font(.footnote)
            .foregroundStyle(Theme.rowSecondary)
            .padding(.horizontal, 4)
        }
      }
      .padding(16)
    }
    .background(Theme.canvas)
    .navigationTitle("Date & Schedule")
    .navigationBarTitleDisplayMode(.inline)
  }

  private var summary: String? {
    guard let next = ScheduledTransactionDraft.nextDate(repeating: date, frequency: frequency) else {
      return nil
    }
    let nextDay = LedgerDate.shortDateString(fromISO: next.isoDateString)
    return "This transaction stays as it is. Saving adds a scheduled transaction from \(nextDay), listed in Scheduled."
  }
}

private struct PrimedInlineDatePicker: UIViewRepresentable {
  @Binding var date: Date

  func makeCoordinator() -> Coordinator {
    Coordinator(date: $date)
  }

  func makeUIView(context: Context) -> PrimedDatePickerView {
    let view = PrimedDatePickerView()
    view.picker.tintColor = UIColor(Theme.accent)
    view.picker.date = date
    view.picker.addTarget(
      context.coordinator,
      action: #selector(Coordinator.changed(_:)),
      for: .valueChanged
    )
    return view
  }

  func updateUIView(_ view: PrimedDatePickerView, context: Context) {
    context.coordinator.date = $date
    if view.picker.date != date {
      view.picker.date = date
    }
    view.picker.tintColor = UIColor(Theme.accent)
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize,
    uiView: PrimedDatePickerView,
    context: Context
  ) -> CGSize? {
    let width = proposal.width ?? uiView.bounds.width
    guard width > 1 else {
      return uiView.bounds.size
    }
    return uiView.prime(width: width)
  }

  final class Coordinator: NSObject {
    var date: Binding<Date>

    init(date: Binding<Date>) {
      self.date = date
    }

    @objc func changed(_ picker: UIDatePicker) {
      date.wrappedValue = picker.date
    }
  }
}

private final class PrimedDatePickerView: UIView {
  static let compressedMinimumHeight: CGFloat = 324

  let picker: UIDatePicker = {
    let picker = UIDatePicker()
    picker.datePickerMode = .date
    picker.preferredDatePickerStyle = .inline
    picker.calendar = .current
    picker.locale = .current
    return picker
  }()

  private var lockedHeight: CGFloat = 0

  override init(frame: CGRect) {
    super.init(frame: frame)
    clipsToBounds = true
  }

  required init?(coder: NSCoder) {
    return nil
  }

  @discardableResult
  func prime(width: CGFloat) -> CGSize {
    if picker.superview == nil {
      addSubview(picker)
    }
    let measured = twoPassHeight(width: width)
    let height: CGFloat
    if abs(measured - Self.compressedMinimumHeight) < 0.5 {
      height = max(measured, Self.reservedHeight(forWidth: width))
    } else {
      height = measured
    }
    lockedHeight = height
    applyFrames(width: width, height: height)
    return CGSize(width: width, height: height)
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    guard picker.superview != nil, lockedHeight > 1 else {
      return
    }
    applyFrames(width: bounds.width, height: lockedHeight)
  }

  private func twoPassHeight(width: CGFloat) -> CGFloat {
    let fitting = CGSize(width: width, height: UIView.layoutFittingExpandedSize.height)
    bounds.size.width = width
    picker.frame.size.width = width
    picker.setNeedsLayout()
    picker.layoutIfNeeded()
    var height = picker.sizeThatFits(fitting).height
    picker.frame.size.height = max(height, 1)
    picker.setNeedsLayout()
    picker.layoutIfNeeded()
    height = max(height, picker.sizeThatFits(fitting).height)
    guard let calendar = Self.calendarView(in: picker) else {
      return height
    }
    calendar.setNeedsLayout()
    calendar.layoutIfNeeded()
    let first = calendar.sizeThatFits(fitting).height
    calendar.bounds.size.height = max(first, 1)
    calendar.setNeedsLayout()
    calendar.layoutIfNeeded()
    let second = calendar.sizeThatFits(fitting).height
    return max(height, first, second)
  }

  private func applyFrames(width: CGFloat, height: CGFloat) {
    picker.frame = CGRect(x: 0, y: 0, width: width, height: height)
    bounds.size = CGSize(width: width, height: height)
    if let calendar = Self.calendarView(in: picker) {
      calendar.bounds.size.height = height
    }
  }

  private static func reservedHeight(forWidth width: CGFloat) -> CGFloat {
    let cell = floor(width / 7)
    return 54 + 22 + (6 * cell)
  }

  private static func calendarView(in view: UIView) -> UIView? {
    if String(describing: type(of: view)).contains("UICalendarView") {
      return view
    }
    return view.subviews.lazy.compactMap { calendarView(in: $0) }.first
  }
}

private struct PayeeSuggestionKey: Hashable {
  let payeeName: String
  let accountID: String
}
