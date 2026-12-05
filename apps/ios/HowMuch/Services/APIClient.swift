import Foundation

extension Notification.Name {
  /// Posted when a request made with a saved session proves that the session
  /// is no longer accepted by the server. AppModel owns the transition back
  /// to the connection screen; the client remains usable by sign-in flows.
  static let howMuchAuthenticationExpired = Notification.Name("HowMuch.AuthenticationExpired")
}

enum APIClientError: LocalizedError {
  case invalidBaseURL
  case invalidResponse
  case server(String)
  /// 404 `resource_not_found`: the server answered and the record is not
  /// there. Its message is the server's, exactly as `.server` would show it.
  case notFound(String)
  /// 409 `conflict`: the entity already exists or changed underneath the
  /// request. Its message is the server's, exactly as `.server` would show it.
  case conflict(String)
  case reconciliationMismatch(ReconciliationMismatchDetail)
  case accountPreferencesConflict
  case endpointUnsupported
  case httpStatus(Int)
  case authenticationExpired
  case decoding(String)
  case validation(String)
  /// 409 `plan_not_empty` from `import_snapshot`: the plan already holds a
  /// ledger, so a snapshot cannot be imported into it.
  case planNotEmpty(String)
  /// 409 `ynab_mirror_plan` from `import_snapshot`: the plan was imported from YNAB.
  case ynabMirrorPlan(String)
  /// 403 from `import_snapshot`: only the plan's owner may import.
  case ownerRequired(String)
  /// 413 `payload_too_large`.
  case payloadTooLarge

  var errorDescription: String? {
    switch self {
    case .invalidBaseURL:
      return "Enter a valid API base URL."
    case .invalidResponse:
      return "The API returned an invalid response."
    case .server(let message), .notFound(let message), .conflict(let message):
      return message
    case .reconciliationMismatch(let detail):
      return detail.message
    case .accountPreferencesConflict:
      return "Account groups changed on another device."
    case .endpointUnsupported:
      return "This server does not support account group sync."
    case .httpStatus(let code):
      return "The API request failed with status \(code)."
    case .authenticationExpired:
      return "Your session has expired. Sign in again."
    case .decoding(let message):
      return "Could not decode API data: \(message)"
    case .validation(let message), .planNotEmpty(let message), .ynabMirrorPlan(let message), .ownerRequired(let message):
      return message
    case .payloadTooLarge:
      return "This is too much to send in one go."
    }
  }
}

enum ExportEverythingFormat {
  case archive
  case transactionsCSV
}

/// Route literals supply separators; interpolated IDs are always one opaque segment.
private struct RequestPath: ExpressibleByStringInterpolation {
  let value: String
  let valid: Bool

  init(stringLiteral value: String) {
    self.value = value
    valid = true
  }

  init(stringInterpolation: StringInterpolation) {
    value = stringInterpolation.value
    valid = stringInterpolation.valid
  }

  static func encode(_ segment: String) -> String? {
    guard !segment.isEmpty, segment != ".", segment != ".." else { return nil }
    return segment.addingPercentEncoding(withAllowedCharacters: CharacterSet(
      charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()"
    ))
  }

  struct StringInterpolation: StringInterpolationProtocol {
    var value = ""
    var valid = true

    init(literalCapacity: Int, interpolationCount: Int) {
      value.reserveCapacity(literalCapacity)
    }

    mutating func appendLiteral(_ literal: String) { value += literal }

    mutating func appendInterpolation(_ id: String) {
      guard let encoded = RequestPath.encode(id) else {
        valid = false
        return
      }
      value += encoded
    }
  }
}

struct APIClient {
  let settings: APISettings
  static let transactionPageSize = 100
  /// The largest page the API serves. The first page and the plan-wide
  /// horizon fill stay at `transactionPageSize`, so launch loads no more rows
  /// than before; Load older and a focused account's date-bounded fill use
  /// this, so walking back takes fewer requests.
  static let largestTransactionPageSize = 250
  /// The largest request body `import_snapshot` accepts.
  static let snapshotByteLimit = 8 * 1024 * 1024

  func fetchAuthStatus() async throws -> AuthStatusPayload {
    let response: APIEnvelope<AuthStatusPayload> = try await request(path: "/api/auth/status")
    return response.data
  }

  func login(username: String, password: String) async throws -> AuthTokenPayload {
    let response: APIEnvelope<AuthTokenPayload> = try await request(
      path: "/api/auth/token",
      method: "POST",
      body: LoginRequest(username: username, password: password)
    )
    return response.data
  }

  func logout() async throws {
    let _: APIEnvelope<LogoutPayload> = try await request(
      path: "/api/auth/logout",
      method: "POST",
      body: EmptyRequest()
    )
  }

  /// Personal API tokens are managed with the signed-in session. Call these
  /// only when `AuthStatusPayload.nativePersonalTokens` is true: an older
  /// server answers 401, which signs every surface out.
  func fetchPersonalAPITokens() async throws -> [PersonalAPIToken] {
    let response: APIEnvelope<PersonalAPITokensPayload> = try await request(path: "/api/auth/personal-tokens")
    return response.data.tokens
  }

  func createPersonalAPIToken(name: String) async throws -> CreatedPersonalAPIToken {
    let response: APIEnvelope<CreatedPersonalAPIToken> = try await request(
      path: "/api/auth/personal-tokens",
      method: "POST",
      body: PersonalAPITokenCreateRequest(name: name)
    )
    return response.data
  }

  func revokePersonalAPIToken(id: String) async throws -> PersonalAPIToken {
    let response: APIEnvelope<PersonalAPITokenPayload> = try await request(
      path: "/api/auth/personal-tokens/\(id)",
      method: "DELETE"
    )
    return response.data.token
  }

  func fetchReferenceData(planID: String) async throws -> ReferenceData {
    async let planSettings = fetchPlanSettings(planID: planID)
    async let accounts = fetchAccounts(planID: planID)
    async let categories = fetchCategories(planID: planID)
    async let payees = fetchPayees(planID: planID)
    async let accountPreferences = fetchAccountPreferences(planID: planID)

    return try await ReferenceData(
      planSettings: planSettings,
      accounts: accounts,
      categoryGroups: categories,
      payees: payees,
      accountPreferences: accountPreferences
    )
  }

  func fetchPlans() async throws -> [PlanSummary] {
    let response: APIEnvelope<PlansPayload> = try await request(path: "/v1/plans")
    return response.data.plans
  }

  func fetchPlanSettings(planID: String) async throws -> PlanSettings {
    let response: APIEnvelope<PlanSettingsPayload> = try await request(path: "/v1/plans/\(planID)/settings")
    return response.data.settings
  }

  func fetchAccounts(planID: String) async throws -> [Account] {
    let response: APIEnvelope<AccountsPayload> = try await request(path: "/v1/plans/\(planID)/accounts")
    return response.data.accounts.filter { !$0.deleted }
  }

  func updateAccount(planID: String, accountID: String, name: String?, icon: String?, type: String?) async throws -> Account {
    let response: APIEnvelope<AccountPayload> = try await request(
      path: "/v1/plans/\(planID)/accounts/\(accountID)",
      method: "PATCH",
      body: AccountUpdateRequest(name: name, icon: icon, type: type)
    )
    return response.data.account
  }

  func setAccountClosed(planID: String, accountID: String, closed: Bool) async throws -> Account {
    let response: APIEnvelope<AccountPayload> = try await request(
      path: "/v1/plans/\(planID)/accounts/\(accountID)",
      method: "PATCH",
      body: AccountUpdateRequest(name: nil, icon: nil, type: nil, closed: closed)
    )
    return response.data.account
  }

  /// The server refuses (409) an account with transactions, transfers or
  /// schedules; only an unused account is deleted.
  func deleteAccount(planID: String, accountID: String) async throws {
    let _: APIEnvelope<AccountPayload> = try await request(
      path: "/v1/plans/\(planID)/accounts/\(accountID)",
      method: "DELETE"
    )
  }

  func createAccount(
    planID: String,
    name: String,
    type: String,
    balance: Int,
    icon: String?,
    onBudget: Bool
  ) async throws -> Account {
    let response: APIEnvelope<AccountPayload> = try await request(
      path: "/v1/plans/\(planID)/accounts",
      method: "POST",
      body: AccountCreateRequest(
        name: name,
        type: type,
        balance: balance,
        icon: icon,
        onBudget: onBudget
      )
    )
    return response.data.account
  }

  func fetchAccountPreferences(planID: String) async throws -> SyncedAccountPreferences? {
    // Account preferences sync between a user's devices. The on-device engine
    // has one device and no user principal (it answers 403), and the app
    // already keeps the same preferences locally.
    guard !settings.isLocal else {
      return nil
    }
    do {
      let response: APIEnvelope<AccountPreferencesPayload> = try await request(
        path: "/v1/plans/\(planID)/account_preferences"
      )
      guard let preferences = response.data.accountPreferences else { return nil }
      return SyncedAccountPreferences(
        preferences: preferences.presentationPreferences,
        revision: response.data.accountPreferencesRevision
      )
    } catch APIClientError.endpointUnsupported {
      return nil
    }
  }

  func updateAccountPreferences(
    planID: String,
    preferences: AccountPresentationPreferences,
    expectedRevision: Int
  ) async throws -> SyncedAccountPreferences {
    guard !settings.isLocal else {
      throw APIClientError.endpointUnsupported
    }
    let response: APIEnvelope<AccountPreferencesPayload> = try await request(
      path: "/v1/plans/\(planID)/account_preferences",
      method: "PUT",
      body: AccountPreferencesWriteRequest(
        accountPreferences: APIAccountPreferences(preferences),
        expectedRevision: expectedRevision
      )
    )
    guard let saved = response.data.accountPreferences else {
      throw APIClientError.invalidResponse
    }
    return SyncedAccountPreferences(
      preferences: saved.presentationPreferences,
      revision: response.data.accountPreferencesRevision
    )
  }

  func fetchCategories(planID: String) async throws -> [CategoryGroup] {
    let response: APIEnvelope<CategoriesPayload> = try await request(path: "/v1/plans/\(planID)/categories")
    return response.data.categoryGroups.filter { !$0.deleted }
  }

  /// Creates a category group on a HowMuch-native plan. The id is chosen here,
  /// so a retried create cannot make a second group.
  func createCategoryGroup(planID: String, id: String, name: String) async throws {
    let _: APIEnvelope<IgnoredPayload> = try await request(
      path: "/v1/plans/\(planID)/category_groups",
      method: "POST",
      headers: ["Idempotency-Key": id],
      body: CategoryGroupCreateRequest(categoryGroup: .init(id: id, name: name))
    )
  }

  func createCategory(planID: String, id: String, groupID: String, name: String) async throws {
    let _: APIEnvelope<IgnoredPayload> = try await request(
      path: "/v1/plans/\(planID)/categories",
      method: "POST",
      headers: ["Idempotency-Key": id],
      body: CategoryCreateRequest(category: .init(id: id, categoryGroupId: groupID, name: name))
    )
  }

  func fetchPayees(planID: String) async throws -> [Payee] {
    let response: APIEnvelope<PayeesPayload> = try await request(path: "/v1/plans/\(planID)/payees")
    return response.data.payees.filter { $0.deleted != true }
  }

  func fetchPayeeDefaults(planID: String, payeeName: String, accountID: String) async throws -> PayeeDefaults {
    let response: APIEnvelope<PayeeDefaultsPayload> = try await request(
      path: "/v1/plans/\(planID)/payee_defaults",
      queryItems: [URLQueryItem(name: "payee_name", value: payeeName), URLQueryItem(name: "account_id", value: accountID)]
    )
    return response.data.payeeDefaults
  }

  func fetchTransactions(
    planID: String,
    accountID: String? = nil,
    offset: Int = 0,
    sinceDate: String? = nil,
    untilDate: String? = nil,
    type: String? = nil,
    q: String? = nil,
    limit: Int = transactionPageSize
  ) async throws -> TransactionPage {
    var queryItems = [
      URLQueryItem(name: "limit", value: String(limit)),
      URLQueryItem(name: "offset", value: String(offset)),
    ]
    if let sinceDate {
      queryItems.append(URLQueryItem(name: "since_date", value: sinceDate))
    }
    if let untilDate {
      queryItems.append(URLQueryItem(name: "until_date", value: untilDate))
    }
    if let type {
      queryItems.append(URLQueryItem(name: "type", value: type))
    }
    if let q, !q.isEmpty {
      queryItems.append(URLQueryItem(name: "q", value: q))
    }
    let path = accountID.map { id -> RequestPath in "/v1/plans/\(planID)/accounts/\(id)/transactions" }
      ?? "/v1/plans/\(planID)/transactions"
    let response: APIEnvelope<TransactionsPayload> = try await request(
      path: path,
      queryItems: queryItems
    )
    return TransactionPage(
      transactions: response.data.transactions.filter { !$0.deleted },
      hasMore: response.data.hasMore ?? false,
      nextOffset: response.data.nextOffset,
      serverKnowledge: response.data.serverKnowledge,
      cursorDate: response.data.transactions.last?.date
    )
  }

  func fetchAllUnapprovedTransactions(planID: String) async throws -> [Transaction] {
    for _ in 0..<3 {
      var transactions: [String: Transaction] = [:]
      var expectedKnowledge: Int?
      var offset = 0
      var changed = false
      while true {
        let page = try await fetchTransactions(planID: planID, offset: offset, type: "unapproved")
        guard let knowledge = page.serverKnowledge else {
          throw APIClientError.invalidResponse
        }
        if let expectedKnowledge, knowledge != expectedKnowledge {
          changed = true
          break
        }
        expectedKnowledge = knowledge
        for transaction in page.transactions {
          transactions[transaction.id] = transaction
        }
        guard page.hasMore, let nextOffset = page.nextOffset else {
          return transactions.values.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
        }
        offset = nextOffset
      }
      if !changed {
        return transactions.values.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
      }
    }
    throw APIClientError.server("Transactions changed while the approval queue was loading. Try again.")
  }

  func fetchTransaction(planID: String, transactionID: String) async throws -> Transaction {
    let response: APIEnvelope<TransactionPayload> = try await request(
      path: "/v1/plans/\(planID)/transactions/\(transactionID)"
    )
    return response.data.transaction
  }

  /// How many live unapproved rows the plan has, without fetching any of them.
  /// One bounded server-side count, so launch no longer waits on a full walk of
  /// the queue just to label the inbox.
  func fetchUnapprovedCount(planID: String, accountID: String? = nil) async throws -> Int {
    let path = accountID.map { id -> RequestPath in "/v1/plans/\(planID)/accounts/\(id)/transactions/unapproved_count" }
      ?? "/v1/plans/\(planID)/transactions/unapproved_count"
    let response: APIEnvelope<UnapprovedCountPayload> = try await request(path: path)
    return response.data.count
  }

  func fetchScheduledTransactions(planID: String) async throws -> [ScheduledTransaction] {
    let response: APIEnvelope<ScheduledTransactionsPayload> = try await request(
      path: "/v1/plans/\(planID)/scheduled_transactions"
    )
    return response.data.scheduledTransactions.filter { !$0.deleted }
  }

  func createScheduledTransaction(planID: String, idempotencyKey: String, request scheduledTransaction: ScheduledTransactionWriteRequest) async throws -> ScheduledTransaction {
    let response: APIEnvelope<ScheduledTransactionPayload> = try await request(
      path: "/v1/plans/\(planID)/scheduled_transactions",
      method: "POST",
      headers: ["Idempotency-Key": idempotencyKey],
      body: ScheduledTransactionWriteEnvelope(scheduledTransaction: scheduledTransaction)
    )
    return response.data.scheduledTransaction
  }

  func createPayee(planID: String, name: String) async throws -> Payee {
    struct Body: Encodable { let payee: [String: String] }
    struct Payload: Decodable { let payee: Payee }
    let response: APIEnvelope<Payload> = try await request(
      path: "/v1/plans/\(planID)/payees",
      method: "POST",
      body: Body(payee: ["name": name])
    )
    return response.data.payee
  }

  func updateScheduledTransaction(planID: String, scheduleID: String, idempotencyKey: String, request scheduledTransaction: ScheduledTransactionWriteRequest) async throws -> ScheduledTransaction {
    let response: APIEnvelope<ScheduledTransactionPayload> = try await request(
      path: "/v1/plans/\(planID)/scheduled_transactions/\(scheduleID)",
      method: "PATCH",
      headers: ["Idempotency-Key": idempotencyKey],
      body: ScheduledTransactionWriteEnvelope(scheduledTransaction: scheduledTransaction)
    )
    return response.data.scheduledTransaction
  }

  func deleteScheduledTransaction(planID: String, scheduleID: String, idempotencyKey: String) async throws -> ScheduledTransaction {
    let response: APIEnvelope<ScheduledTransactionPayload> = try await request(
      path: "/v1/plans/\(planID)/scheduled_transactions/\(scheduleID)",
      method: "DELETE",
      headers: ["Idempotency-Key": idempotencyKey]
    )
    return response.data.scheduledTransaction
  }

  func materializeScheduledOccurrence(
    planID: String,
    scheduleID: String,
    idempotencyKey: String,
    occurrenceDate: String,
    enteredDate: String
  ) async throws -> ScheduledOccurrencePayload {
    let response: APIEnvelope<ScheduledOccurrencePayload> = try await request(
      path: "/v1/plans/\(planID)/scheduled_transactions/\(scheduleID)/materialize",
      method: "POST",
      headers: ["Idempotency-Key": idempotencyKey],
      body: ScheduledOccurrenceRequest(occurrenceDate: occurrenceDate, date: enteredDate)
    )
    return response.data
  }

  /// Every card's payment terms. Local mode answers from the on-device engine.
  func fetchCardPaymentTerms(planID: String) async throws -> [CardPaymentTerms] {
    let response: APIEnvelope<CardPaymentTermsListPayload> = try await request(
      path: "/v1/plans/\(planID)/card_payment_terms"
    )
    return response.data.cardPaymentTerms
  }

  /// PUT replaces the whole row: send every field.
  func putCardPaymentTerms(planID: String, terms: CardPaymentTerms, idempotencyKey: String) async throws -> CardPaymentTerms {
    let response: APIEnvelope<CardPaymentTermsPayload> = try await request(
      path: "/v1/plans/\(planID)/accounts/\(terms.accountID)/card_payment_terms",
      method: "PUT",
      headers: ["Idempotency-Key": idempotencyKey],
      body: CardPaymentTermsWriteEnvelope(cardPaymentTerms: terms)
    )
    return response.data.cardPaymentTerms
  }

  func deleteCardPaymentTerms(planID: String, accountID: String, idempotencyKey: String) async throws {
    let _: APIEnvelope<CardPaymentTermsPayload> = try await request(
      path: "/v1/plans/\(planID)/accounts/\(accountID)/card_payment_terms",
      method: "DELETE",
      headers: ["Idempotency-Key": idempotencyKey]
    )
  }

  /// The current and next cycle of every card with terms, as of the
  /// device's local today, so the phone and its reminders agree on the day.
  func fetchCardPayments(planID: String, asOf: String = Date.now.isoDateString) async throws -> CardPaymentsPayload {
    let response: APIEnvelope<CardPaymentsPayload> = try await request(
      path: "/v1/plans/\(planID)/card_payments",
      queryItems: [URLQueryItem(name: "as_of", value: asOf)]
    )
    return response.data
  }

  func reconcileAccount(
    planID: String,
    accountID: String,
    idempotencyKey: String,
    statementDate: String,
    statementBalance: Int
  ) async throws -> AccountReconciliationPayload {
    let response: APIEnvelope<AccountReconciliationPayload> = try await request(
      path: "/v1/plans/\(planID)/accounts/\(accountID)/reconcile",
      method: "POST",
      headers: ["Idempotency-Key": idempotencyKey],
      body: AccountReconciliationRequest(statementDate: statementDate, statementBalance: statementBalance)
    )
    return response.data
  }

  func fetchAccountReconciliation(
    planID: String,
    accountID: String,
    statementDate: String
  ) async throws -> AccountReconciliationPreview {
    let response: APIEnvelope<AccountReconciliationPreview> = try await request(
      path: "/v1/plans/\(planID)/accounts/\(accountID)/reconciliation",
      queryItems: [URLQueryItem(name: "statement_date", value: statementDate)]
    )
    return response.data
  }

  func fetchSpendingBreakdown(
    planID: String,
    from: String?,
    to: String?,
    accountIDs: [String] = [],
    categoryIDs: [String] = [],
    netRefunds: Bool = false
  ) async throws -> SpendingBreakdownReport {
    try await report(
      path: "/api/reports/spending-breakdown", planID: planID, from: from, to: to,
      interval: nil, accountIDs: accountIDs, categoryIDs: categoryIDs,
      extraQueryItems: Self.netRefundsQuery(netRefunds)
    )
  }

  /// Asks a report to take refunds (inflows filed under a spending category)
  /// off spending instead of counting them as income. A server from before
  /// the option ignores it and answers by sign.
  private static func netRefundsQuery(_ netRefunds: Bool) -> [URLQueryItem] {
    netRefunds ? [URLQueryItem(name: "net_refunds", value: "true")] : []
  }

  func fetchIncomeVsSpending(
    planID: String,
    from: String?,
    to: String?,
    interval: ReportInterval,
    accountIDs: [String] = [],
    categoryIDs: [String] = [],
    netRefunds: Bool = false
  ) async throws -> IncomeVsSpendingReport {
    try await report(
      path: "/api/reports/income-vs-spending", planID: planID, from: from, to: to,
      interval: interval.rawValue, accountIDs: accountIDs, categoryIDs: categoryIDs,
      extraQueryItems: Self.netRefundsQuery(netRefunds)
    )
  }

  func fetchIncomeVsSpendingGroups(
    planID: String,
    from: String?,
    to: String?,
    accountIDs: [String] = [],
    categoryIDs: [String] = [],
    netRefunds: Bool = false
  ) async throws -> IncomeVsSpendingGroupsReport {
    try await report(
      path: "/api/reports/income-vs-spending-groups", planID: planID, from: from, to: to,
      interval: nil, accountIDs: accountIDs, categoryIDs: categoryIDs,
      extraQueryItems: Self.netRefundsQuery(netRefunds)
    )
  }

  /// `includeClosedAccounts` keeps a closed account's history in the series:
  /// without it, paying off a card and closing it reads as a drop in net
  /// worth, because the card's past balances vanish while the payment stays.
  func fetchNetWorth(
    planID: String,
    from: String?,
    to: String?,
    interval: ReportInterval,
    accountIDs: [String] = [],
    includeClosedAccounts: Bool = false
  ) async throws -> NetWorthReport {
    try await report(
      path: "/api/reports/net-worth", planID: planID, from: from, to: to,
      interval: interval.rawValue, accountIDs: accountIDs,
      extraQueryItems: includeClosedAccounts ? [URLQueryItem(name: "include_closed_accounts", value: "true")] : []
    )
  }

  /// Deliberately takes no date range: the server replays income lots from
  /// `from`, so the weighted age is only honest over the full history.
  func fetchAgeOfMoney(planID: String, interval: ReportInterval, accountIDs: [String] = []) async throws -> AgeOfMoneyReport {
    try await report(
      path: "/api/reports/age-of-money", planID: planID, from: nil, to: nil,
      interval: interval.rawValue, accountIDs: accountIDs
    )
  }

  func fetchRewards(
    planID: String,
    from: String?,
    to: String?,
    accountIDs: [String] = [],
    group: RewardGroupBy
  ) async throws -> RewardsReport {
    try await report(
      path: "/api/reports/rewards", planID: planID, from: from, to: to,
      interval: nil, accountIDs: accountIDs, group: group.rawValue
    )
  }

  func fetchRewardsTrackerSnapshot(planID: String) async throws -> RewardsTrackerSnapshot {
    let response: APIEnvelope<RewardsTrackerSnapshot> = try await request(
      path: "/api/import/rewards-tracker",
      queryItems: [URLQueryItem(name: "plan_id", value: planID)]
    )
    return response.data
  }

  func importRewardsTracker(planID: String, payloadJSON: Data) async throws -> RewardsTrackerImportResult {
    let payload = try RewardsImportFile.wholeSettings(payloadJSON)
    let body = try Self.verbatimPayloadBody(planID: planID, payload: payload)
    let response: APIEnvelope<RewardsTrackerImportResult> = try await executeRequest(
      path: "/api/import/rewards-tracker",
      method: "POST",
      bodyData: body
    )
    return response.data
  }

  func importRewardsAccountConfig(planID: String, accountID: String, payloadJSON: Data) async throws -> CreditCard {
    _ = try RewardsImportFile.accountConfig(payloadJSON)
    let payload = try JSONSerialization.jsonObject(with: payloadJSON)
    let body = try Self.verbatimPayloadBody(planID: planID, payload: payload)
    let response: APIEnvelope<RewardCardPayload> = try await executeRequest(
      path: "/api/rewards/accounts", appendedPathSegments: [accountID, "config"], method: "PUT", bodyData: body
    )
    return response.data.card
  }

  /// The payload goes through `JSONSerialization`, not `CreditCard`, so absent keys,
  /// explicit nulls and unknown configuration reach the server unchanged.
  private static func verbatimPayloadBody(planID: String, payload: Any) throws -> Data {
    let envelope: [String: Any] = ["plan_id": planID, "payload": payload]
    return try JSONSerialization.data(withJSONObject: envelope)
  }

  func createRewardCard(planID: String, card: CreditCard) async throws -> CreditCard {
    let response: APIEnvelope<RewardCardPayload> = try await executeRequest(
      path: "/api/rewards/cards",
      method: "POST",
      bodyData: try rewardCardBody(planID: planID, card: card, clearMissing: false)
    )
    return response.data.card
  }

  /// `appliesFrom` is "current_period", "next_period" or "everywhere": when
  /// changed rules take effect. Earlier periods keep their rules otherwise.
  func updateRewardCard(
    planID: String, cardID: String, card: CreditCard, appliesFrom: String? = nil
  ) async throws -> CreditCard {
    var body: [String: Any] = ["plan_id": planID, "card": card.jsonObject(clearMissing: true)]
    if let appliesFrom { body["applies_from"] = appliesFrom }
    let response: APIEnvelope<RewardCardPayload> = try await executeRequest(
      path: "/api/rewards/cards/\(cardID)",
      method: "PATCH",
      bodyData: try JSONSerialization.data(withJSONObject: body)
    )
    return response.data.card
  }

  func deleteRewardCard(planID: String, cardID: String) async throws -> CreditCard {
    let body = try JSONSerialization.data(withJSONObject: ["plan_id": planID])
    let response: APIEnvelope<RewardCardPayload> = try await executeRequest(
      path: "/api/rewards/cards/\(cardID)",
      method: "DELETE",
      bodyData: body
    )
    return response.data.card
  }

  func updateRewardSettings(planID: String, milesValuation: Double) async throws -> RewardSettings {
    let body = try JSONSerialization.data(withJSONObject: [
      "plan_id": planID,
      "milesValuation": milesValuation,
    ])
    let response: APIEnvelope<RewardSettingsPayload> = try await executeRequest(
      path: "/api/rewards/settings",
      method: "PATCH",
      bodyData: body
    )
    return response.data.settings
  }

  private func rewardCardBody(planID: String, card: CreditCard, clearMissing: Bool) throws -> Data {
    try JSONSerialization.data(withJSONObject: [
      "plan_id": planID,
      "card": card.jsonObject(clearMissing: clearMissing),
    ])
  }

  func createTransaction(planID: String, request body: TransactionWriteRequest) async throws -> Transaction {
    let response: APIEnvelope<TransactionPayload> = try await request(
      path: "/v1/plans/\(planID)/transactions",
      method: "POST",
      body: TransactionWriteEnvelope(transaction: body)
    )
    return response.data.transaction
  }

  /// The plan's whole ledger in the `howmuch-plan-snapshot` format, as JSON
  /// bytes. The snapshot object is re-serialised with `JSONSerialization`
  /// (sorted keys, so the same ledger always gives the same bytes), never
  /// through models: this client's snake-case coding would rename its keys.
  func exportSnapshot(planID: String) async throws -> Data {
    let data = try await executeRawRequest(path: "/v1/plans/\(planID)/export_snapshot", bodyData: nil)
    return try SnapshotImport.snapshot(fromExportResponse: data)
  }

  /// "Export everything": the plan as one `howmuch-export` JSON archive, or
  /// every live transaction as CSV. The bytes are the server's file, unchanged.
  func exportEverything(planID: String, format: ExportEverythingFormat) async throws -> Data {
    try await executeRawRequest(
      path: "/v1/plans/\(planID)/export",
      appendedPathSegments: format == .transactionsCSV ? ["transactions.csv"] : [],
      bodyData: nil
    )
  }

  /// Imports snapshot bytes (from `exportSnapshot`) into an empty plan.
  /// Returns whether the server replayed an earlier import with this key.
  @discardableResult
  func importSnapshot(planID: String, idempotencyKey: String, snapshot: Data) async throws -> Bool {
    let data = try await executeRawRequest(
      path: "/v1/plans/\(planID)/import_snapshot",
      method: "POST",
      headers: ["Idempotency-Key": idempotencyKey],
      bodyData: SnapshotImport.requestBody(snapshot: snapshot)
    )
    do {
      return try decoder.decode(APIEnvelope<SnapshotImportPayload>.self, from: data).data.replayed
    } catch {
      throw APIClientError.decoding(error.localizedDescription)
    }
  }

  private func report<Payload: Decodable>(
    path: RequestPath,
    planID: String,
    from: String?,
    to: String?,
    interval: String?,
    accountIDs: [String] = [],
    categoryIDs: [String] = [],
    group: String? = nil,
    extraQueryItems: [URLQueryItem] = []
  ) async throws -> Payload {
    // plan_id is mandatory on every report call: without it the API silently
    // answers for its configured default plan.
    var queryItems = [URLQueryItem(name: "plan_id", value: planID)]
    if let from {
      queryItems.append(URLQueryItem(name: "from", value: from))
    }
    if let to {
      queryItems.append(URLQueryItem(name: "to", value: to))
    }
    if let interval {
      queryItems.append(URLQueryItem(name: "interval", value: interval))
    }
    if !accountIDs.isEmpty {
      queryItems.append(URLQueryItem(name: "account_ids", value: accountIDs.sorted().joined(separator: ",")))
    }
    if !categoryIDs.isEmpty {
      queryItems.append(URLQueryItem(name: "category_ids", value: categoryIDs.sorted().joined(separator: ",")))
    }
    if let group {
      queryItems.append(URLQueryItem(name: "group", value: group))
    }
    queryItems.append(contentsOf: extraQueryItems)

    let response: APIEnvelope<Payload> = try await request(path: path, queryItems: queryItems)
    return response.data
  }

  private func request<Payload: Decodable>(
    path: RequestPath,
    queryItems: [URLQueryItem] = [],
    method: String = "GET",
    headers: [String: String] = [:]
  ) async throws -> Payload {
    try await executeRequest(path: path, queryItems: queryItems, method: method, headers: headers, bodyData: nil)
  }

  private func request<Payload: Decodable, Body: Encodable>(
    path: RequestPath,
    queryItems: [URLQueryItem] = [],
    method: String = "GET",
    headers: [String: String] = [:],
    body: Body
  ) async throws -> Payload {
    try await executeRequest(path: path, queryItems: queryItems, method: method, headers: headers, bodyData: try encoder.encode(body))
  }

  private func executeRequest<Payload: Decodable>(
    path: RequestPath,
    appendedPathSegments: [String] = [],
    queryItems: [URLQueryItem] = [],
    method: String = "GET",
    headers: [String: String] = [:],
    bodyData: Data?
  ) async throws -> Payload {
    let data = try await executeRawRequest(
      path: path,
      appendedPathSegments: appendedPathSegments,
      queryItems: queryItems,
      method: method,
      headers: headers,
      bodyData: bodyData
    )
    do {
      return try decoder.decode(Payload.self, from: data)
    } catch {
      throw APIClientError.decoding(error.localizedDescription)
    }
  }

  /// Sends one request and maps a failure status to `APIClientError`.
  /// Returns a successful response's body undecoded.
  private func executeRawRequest(
    path: RequestPath,
    appendedPathSegments: [String] = [],
    queryItems: [URLQueryItem] = [],
    method: String = "GET",
    headers: [String: String] = [:],
    bodyData: Data?
  ) async throws -> Data {
    let url = try makeURL(path: path, appendedPathSegments: appendedPathSegments, queryItems: queryItems)
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    for (name, value) in headers {
      request.setValue(value, forHTTPHeaderField: name)
    }

    let trimmedToken = settings.sessionToken.trimmingCharacters(in: .whitespacesAndNewlines)
    let requestHasSession = !trimmedToken.isEmpty
    if !trimmedToken.isEmpty {
      request.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")
    }

    if let bodyData {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = bodyData
    }

    let (data, response) = try await send(request)
    guard let httpResponse = response as? HTTPURLResponse else {
      throw APIClientError.invalidResponse
    }

    guard (200 ..< 300).contains(httpResponse.statusCode) else {
      if httpResponse.statusCode == 404, path.value.hasSuffix("/account_preferences") {
        throw APIClientError.endpointUnsupported
      }
      if let serverError = try? decoder.decode(ServerErrorEnvelope.self, from: data) {
        // Login failures are intentionally not treated as session expiry: the
        // settings sheet uses a tokenless client to authenticate. For an
        // already-authenticated request, 401 (or the API's auth-shaped 403)
        // means every surface must return to sign-in together.
        let authFailure = requestHasSession &&
          (httpResponse.statusCode == 401 ||
           (httpResponse.statusCode == 403 && serverError.error.name == "not_authorized"))
        if authFailure {
          postAuthenticationExpiry(token: trimmedToken)
          throw APIClientError.authenticationExpired
        }
        if serverError.error.name == "reconciliation_mismatch",
           let current = serverError.error.currentReconciledBalance,
           let projected = serverError.error.projectedReconciledBalance,
           let statement = serverError.error.statementBalance,
           let difference = serverError.error.difference {
          throw APIClientError.reconciliationMismatch(
            ReconciliationMismatchDetail(
              currentReconciledBalance: current,
              projectedReconciledBalance: projected,
              statementBalance: statement,
              difference: difference,
              message: serverError.error.detail
            )
          )
        }
        if serverError.error.name == "account_preferences_conflict" {
          throw APIClientError.accountPreferencesConflict
        }
        if httpResponse.statusCode == 409, serverError.error.name == "conflict" {
          throw APIClientError.conflict(serverError.error.detail)
        }
        if httpResponse.statusCode == 404, serverError.error.name == "resource_not_found" {
          throw APIClientError.notFound(serverError.error.detail)
        }
        if path.value.hasSuffix("/import_snapshot") {
          switch (httpResponse.statusCode, serverError.error.name) {
          case (409, "plan_not_empty"):
            throw APIClientError.planNotEmpty(serverError.error.detail)
          case (409, "ynab_mirror_plan"):
            throw APIClientError.ynabMirrorPlan(serverError.error.detail)
          case (403, _):
            throw APIClientError.ownerRequired(serverError.error.detail)
          default:
            break
          }
        }
        if httpResponse.statusCode == 413 {
          throw APIClientError.payloadTooLarge
        }
        throw APIClientError.server(serverError.error.detail)
      }
      if requestHasSession && httpResponse.statusCode == 401 {
        postAuthenticationExpiry(token: trimmedToken)
        throw APIClientError.authenticationExpired
      }
      if httpResponse.statusCode == 413 {
        throw APIClientError.payloadTooLarge
      }
      throw APIClientError.httpStatus(httpResponse.statusCode)
    }
    return data
  }

  /// Signs every surface out of a server session the server stopped
  /// accepting. The on-device engine has no session to lose: its token is
  /// repaired on load, so local mode never signs out here.
  private func postAuthenticationExpiry(token: String) {
    guard !settings.isLocal else {
      return
    }
    NotificationCenter.default.post(name: .howMuchAuthenticationExpired, object: token)
  }

  /// The one transport seam. Local mode hands the same request to the
  /// embedded engine; the response goes through the same decoding and error
  /// mapping either way. Engine failures are not `URLError`s, so they are
  /// never mistaken for offline writes and queued for replay.
  private func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
    guard settings.isLocal else {
      return try await URLSession.shared.data(for: request)
    }
    guard
      let url = request.url,
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else {
      throw APIClientError.invalidBaseURL
    }
    let result = try await LocalEngine.shared.handle(
      config: settings.localEngineConfig,
      method: request.httpMethod ?? "GET",
      path: components.percentEncodedPath,
      query: components.percentEncodedQuery,
      headers: request.allHTTPHeaderFields ?? [:],
      body: request.httpBody
    )
    guard let response = HTTPURLResponse(
      url: url,
      statusCode: result.status,
      httpVersion: "HTTP/1.1",
      headerFields: result.headers
    ) else {
      throw APIClientError.invalidResponse
    }
    return (result.body, response)
  }

  private func makeURL(path: RequestPath, appendedPathSegments: [String], queryItems: [URLQueryItem]) throws -> URL {
    guard path.valid, let baseURL = settings.baseURL,
          var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
    else {
      throw APIClientError.invalidBaseURL
    }

    let suffix = try appendedPathSegments.map { segment in
      guard let encoded = RequestPath.encode(segment) else {
        throw APIClientError.invalidBaseURL
      }
      return "/" + encoded
    }.joined()
    let requestPath = path.value + suffix
    let basePath = components.percentEncodedPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    components.percentEncodedPath = basePath.isEmpty ? requestPath : "/\(basePath)\(requestPath)"
    components.queryItems = queryItems.isEmpty ? nil : queryItems
    // `URLQueryItem` leaves "+" bare, and the server's `URLSearchParams` reads
    // a bare "+" as a space. Every "+" left in the encoded query is a literal.
    components.percentEncodedQuery = components.percentEncodedQuery?
      .replacingOccurrences(of: "+", with: "%2B")

    guard let url = components.url else {
      throw APIClientError.invalidBaseURL
    }
    return url
  }

  private var decoder: JSONDecoder {
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return decoder
  }

  private var encoder: JSONEncoder {
    let encoder = JSONEncoder()
    encoder.keyEncodingStrategy = .convertToSnakeCase
    return encoder
  }
}

/// One answer to an outbox write. Unlike the rest of the client, a refusal is
/// returned rather than thrown, with its status, so the outbox can tell "the
/// server has it", "try again later" and "the server said no" apart. Only a
/// transport failure throws.
struct OutboxReply {
  let status: Int
  let data: Data
  /// The server's `detail`, or a generic line when the body carried none.
  let message: String

  var isSuccess: Bool {
    (200 ..< 300).contains(status)
  }
}

extension APIClient {
  func outboxCreate(planID: String, request body: TransactionWriteRequest) async throws -> OutboxReply {
    try await outboxSend(
      path: "/v1/plans/\(planID)/transactions",
      method: "POST",
      body: try encoder.encode(TransactionWriteEnvelope(transaction: body))
    )
  }

  func outboxUpdate(planID: String, transactionID: String, request body: TransactionWriteRequest) async throws -> OutboxReply {
    try await outboxSend(
      path: "/v1/plans/\(planID)/transactions/\(transactionID)",
      method: "PUT",
      body: try encoder.encode(TransactionWriteEnvelope(transaction: body))
    )
  }

  func outboxCleared(
    planID: String,
    transactionID: String,
    expectedCleared: ClearedState,
    cleared: ClearedState
  ) async throws -> OutboxReply {
    try await outboxSend(
      path: "/v1/plans/\(planID)/transactions/\(transactionID)/cleared",
      method: "PATCH",
      body: try encoder.encode(ClearedUpdateRequest(expectedCleared: expectedCleared, cleared: cleared))
    )
  }

  /// Clears only the "To confirm" marker. A folded approval follows as the
  /// batch approve.
  func outboxConfirm(planID: String, transactionID: String) async throws -> OutboxReply {
    try await outboxSend(
      path: "/v1/plans/\(planID)/transactions/\(transactionID)",
      method: "PATCH",
      body: try encoder.encode(ConfirmEnvelope(transaction: .init(needsConfirmation: false)))
    )
  }

  func outboxApprove(planID: String, transactionIDs: [String]) async throws -> OutboxReply {
    try await outboxSend(
      path: "/v1/plans/\(planID)/transactions",
      method: "PATCH",
      body: try encoder.encode(
        TransactionCollectionApprovalEnvelope(transactions: transactionIDs.map { .init(id: $0, approved: true) })
      )
    )
  }

  func outboxDelete(planID: String, transactionID: String, expectedApproved: Bool?) async throws -> OutboxReply {
    var queryItems: [URLQueryItem] = []
    if let expectedApproved {
      queryItems.append(URLQueryItem(name: "expected_approved", value: expectedApproved ? "true" : "false"))
    }
    return try await outboxSend(
      path: "/v1/plans/\(planID)/transactions/\(transactionID)",
      method: "DELETE",
      queryItems: queryItems
    )
  }

  /// Creates a card payment schedule, returning the status rather than
  /// throwing, so a queued Scheduled tap can tell a passing server error
  /// (retry) from a refusal (drop and say so).
  func cardScheduleCreate(
    planID: String,
    idempotencyKey: String,
    body: CardScheduleWriteBody
  ) async throws -> OutboxReply {
    try await outboxSend(
      path: "/v1/plans/\(planID)/scheduled_transactions",
      method: "POST",
      headers: ["Idempotency-Key": idempotencyKey],
      body: try encoder.encode(CardScheduleWriteEnvelope(scheduledTransaction: body))
    )
  }

  /// The schedule in a single-schedule reply, or nil when the body is not one.
  func outboxScheduledTransaction(in reply: OutboxReply) -> ScheduledTransaction? {
    (try? decoder.decode(APIEnvelope<ScheduledTransactionPayload>.self, from: reply.data))?.data.scheduledTransaction
  }

  func outboxFetch(planID: String, transactionID: String) async throws -> OutboxReply {
    try await outboxSend(path: "/v1/plans/\(planID)/transactions/\(transactionID)", method: "GET")
  }

  enum ImportIDLookup {
    /// Every row with the import id, deleted ones included, from one
    /// consistent read of the plan. Empty means it was never created.
    case rows([Transaction])
    /// No consistent answer: the plan kept changing, or the server refused
    /// or sent something unreadable.
    case unknown
  }

  /// Finds the rows carrying `importID`, deleted ones included. A delta
  /// read from knowledge 0 is the only list the server answers with
  /// tombstones, so this walks the whole plan; it is kept for creates from
  /// the old queue, which carry no id of ours to fetch by. The walk must see
  /// one knowledge value throughout, or a row could move between pages.
  func outboxRows(importID: String, planID: String) async throws -> ImportIDLookup {
    for _ in 0 ..< 3 {
      var matches: [Transaction] = []
      var knowledge: Int?
      var offset = 0
      var changed = false
      while true {
        let reply = try await outboxSend(
          path: "/v1/plans/\(planID)/transactions",
          method: "GET",
          queryItems: [
            URLQueryItem(name: "last_knowledge_of_server", value: "0"),
            URLQueryItem(name: "limit", value: "250"),
            URLQueryItem(name: "offset", value: String(offset)),
          ]
        )
        guard reply.isSuccess,
              let page = (try? decoder.decode(APIEnvelope<TransactionsPayload>.self, from: reply.data))?.data,
              let pageKnowledge = page.serverKnowledge else {
          return .unknown
        }
        if let knowledge, knowledge != pageKnowledge {
          changed = true
          break
        }
        knowledge = pageKnowledge
        matches += page.transactions.filter { $0.importID == importID }
        guard page.hasMore == true, !page.transactions.isEmpty else {
          break
        }
        offset = page.nextOffset ?? offset + page.transactions.count
      }
      if !changed {
        return .rows(matches)
      }
    }
    return .unknown
  }

  /// The row in a single-transaction reply, or nil when the body is not one.
  func outboxTransaction(in reply: OutboxReply) -> Transaction? {
    (try? decoder.decode(APIEnvelope<TransactionPayload>.self, from: reply.data))?.data.transaction
  }

  /// The rows in a collection reply.
  func outboxTransactions(in reply: OutboxReply) -> [Transaction]? {
    (try? decoder.decode(APIEnvelope<TransactionCollectionPayload>.self, from: reply.data))?.data.transactions
  }

  private func outboxSend(
    path: RequestPath,
    method: String,
    queryItems: [URLQueryItem] = [],
    headers: [String: String] = [:],
    body: Data? = nil
  ) async throws -> OutboxReply {
    let url = try makeURL(path: path, appendedPathSegments: [], queryItems: queryItems)
    var request = URLRequest(url: url)
    request.httpMethod = method
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    for (name, value) in headers {
      request.setValue(value, forHTTPHeaderField: name)
    }
    let token = settings.sessionToken.trimmingCharacters(in: .whitespacesAndNewlines)
    if !token.isEmpty {
      request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }
    if let body {
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = body
    }
    let (data, response) = try await send(request)
    guard let http = response as? HTTPURLResponse else {
      throw APIClientError.invalidResponse
    }
    let serverError = (try? decoder.decode(ServerErrorEnvelope.self, from: data))?.error
    if !token.isEmpty,
       http.statusCode == 401 || (http.statusCode == 403 && serverError?.name == "not_authorized") {
      // Signed out everywhere, exactly as any other request would be. The
      // outbox keeps the command for when this connection signs in again.
      postAuthenticationExpiry(token: token)
      return OutboxReply(status: 401, data: data, message: APIClientError.authenticationExpired.localizedDescription)
    }
    return OutboxReply(
      status: http.statusCode,
      data: data,
      message: serverError?.detail ?? APIClientError.httpStatus(http.statusCode).localizedDescription
    )
  }
}

private struct ClearedUpdateRequest: Encodable {
  let expectedCleared: ClearedState
  let cleared: ClearedState
}

private struct LoginRequest: Encodable {
  let username: String
  let password: String
}

private struct EmptyRequest: Encodable {}

private struct PersonalAPITokenCreateRequest: Encodable {
  let name: String
}

private struct PersonalAPITokensPayload: Decodable {
  let tokens: [PersonalAPIToken]
}

private struct PersonalAPITokenPayload: Decodable {
  let token: PersonalAPIToken
}

/// A response whose payload the caller does not read.
private struct IgnoredPayload: Decodable {}

private struct CategoryGroupCreateRequest: Encodable {
  struct Group: Encodable {
    let id: String
    let name: String
  }

  let categoryGroup: Group
}

private struct CategoryCreateRequest: Encodable {
  struct NewCategory: Encodable {
    let id: String
    let categoryGroupId: String
    let name: String
  }

  let category: NewCategory
}

private struct LogoutPayload: Decodable {
  let ok: Bool
}

private struct SnapshotImportPayload: Decodable {
  let replayed: Bool
}

extension Error {
  /// Failures where the request provably never reached the server — the only
  /// cases safe to queue for replay. Timeouts and dropped connections are
  /// deliberately excluded: the server may have committed the write before
  /// the failure, and replaying would double-post money.
  var isOfflineError: Bool {
    guard let urlError = self as? URLError else {
      return false
    }
    switch urlError.code {
    case .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost,
         .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff:
      return true
    default:
      return false
    }
  }
}
