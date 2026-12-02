import AppIntents
import Foundation
import UIKit

enum InboxIntentHandoff {
  enum Error: Swift.Error, Equatable, CustomLocalizedStringResourceConvertible {
    case empty
    case payloadTooLarge

    var localizedStringResource: LocalizedStringResource {
      switch self {
      case .empty:
        return "Choose a value."
      case .payloadTooLarge:
        return "That file is too large for Halation. Use a smaller image or a shorter sentence."
      }
    }
  }

  static var store: InboxStore = .shared

  static func textWrite(_ text: String) throws -> InboxWrite {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw Error.empty
    }
    let data = Data(trimmed.utf8)
    guard data.count <= InboxStore.maxPayloadBytes else {
      throw Error.payloadTooLarge
    }
    return InboxWrite(
      source: .appIntent,
      kind: .text,
      filename: "payload.txt",
      data: data
    )
  }

  static func imageWrite(
    _ data: Data,
    filename: String,
    source: InboxSource = .appIntent
  ) throws -> InboxWrite {
    guard !data.isEmpty else {
      throw Error.empty
    }
    guard data.count <= InboxStore.maxPayloadBytes else {
      throw Error.payloadTooLarge
    }
    return InboxWrite(
      source: source,
      kind: .image,
      filename: filename,
      data: data
    )
  }

  @MainActor
  static func enqueue(_ write: InboxWrite) throws {
    try store.write(write)
    let fingerprint = IntentCatalogStore.shared.loadActive()?.connectionFingerprint
    CaptureRouter.shared.enqueue(
      CaptureRequest(kind: .inbox, connectionFingerprint: fingerprint, origin: .inbox)
    )
  }
}

struct AddFromTextIntent: AppIntent {
  static var title: LocalizedStringResource = "Add from Text"
  static var description = IntentDescription(
    "Opens Halation to read a sentence into a transaction. Nothing is saved until you confirm."
  )
  static let supportedModes: IntentModes = .foreground(.immediate)

  @Parameter(title: "Text")
  var text: String

  static var parameterSummary: some ParameterSummary {
    Summary("Add from \(\.$text)")
  }

  @MainActor
  func perform() async throws -> some IntentResult {
    let write: InboxWrite
    do {
      write = try InboxIntentHandoff.textWrite(text)
    } catch InboxIntentHandoff.Error.empty {
      throw $text.needsValueError()
    }
    try InboxIntentHandoff.enqueue(write)
    return .result()
  }
}

/// Reads text a shortcut sends (a bank SMS, a payment notification, a typed
/// sentence) without opening Halation. A transaction waits in the Inbox for
/// approval, as a share does; anything else is dropped without a batch.
struct CheckTextForTransactionIntent: AppIntent {
  enum Error: Swift.Error, CustomLocalizedStringResourceConvertible {
    case signedOut
    case couldNotSave

    var localizedStringResource: LocalizedStringResource {
      switch self {
      case .signedOut:
        return "Sign in to Halation, then run this shortcut again."
      case .couldNotSave:
        return "Halation couldn’t keep this text. Try again."
      }
    }
  }

  static var title: LocalizedStringResource = "Check Text for a Transaction"
  static var description = IntentDescription(
    "Reads text such as a bank SMS or a payment notification. A transaction waits in Halation’s Inbox for you to approve; anything else is ignored. Nothing is saved until you approve it."
  )
  static let supportedModes: IntentModes = .background

  @Parameter(title: "Text")
  var text: String

  @Parameter(
    title: "Source",
    description: "Where the text came from, such as DBS SMS or GrabPay. It helps choose the account."
  )
  var source: String?

  @Parameter(
    title: "Usual Account",
    description: "Used when neither the text nor its source says which account.",
    optionsProvider: AccountNameOptions()
  )
  var account: String?

  static var parameterSummary: some ParameterSummary {
    Summary("Check \(\.$text) for a transaction") {
      \.$source
      \.$account
    }
  }

  /// How long the action waits for the reader before handing back.
  static var readTimeout: Duration = .seconds(15)

  @MainActor
  func perform() async throws -> some IntentResult & ReturnsValue<String> {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      throw $text.needsValueError()
    }
    guard Data(trimmed.utf8).count <= InboxStore.maxPayloadBytes else {
      throw InboxIntentHandoff.Error.payloadTooLarge
    }
    guard let model = IntakeBackgroundRefresh.shared.model, model.settings.isAuthenticated else {
      throw Error.signedOut
    }
    if IntakeLineParser.isClearlyNotATransaction(trimmed) {
      return .result(value: Self.notATransaction)
    }
    let cleanSource = source?.trimmingCharacters(in: .whitespacesAndNewlines)
    let usualAccountID = account.flatMap { picked in
      IntentCatalogStore.shared.loadActive()?.openAccounts.first {
        $0.id == picked || $0.name.caseInsensitiveCompare(picked) == .orderedSame
      }?.id
    }
    let coordinator = IntakeCoordinator.shared
    guard let id = coordinator.addShortcutText(
      trimmed,
      source: cleanSource?.isEmpty == false ? cleanSource : nil,
      usualAccountID: usualAccountID,
      model: model
    ) else {
      throw Error.couldNotSave
    }
    if UIApplication.shared.applicationState != .active {
      // Ask for time to finish the read after the action hands back.
      IntakeBackgroundRefresh.shared.appDidEnterBackground()
    }
    let outcome = await coordinator.shortcutOutcome(id, timeout: Self.readTimeout)
    return .result(value: Self.describe(outcome, coordinator: coordinator, model: model))
  }

  static let notATransaction = "Not a transaction. Nothing was added."

  @MainActor
  static func describe(_ outcome: IntakeShortcutOutcome, coordinator: IntakeCoordinator, model: AppModel) -> String {
    switch outcome {
    case .ignored:
      return notATransaction
    case .reading:
      return "Still reading. If it’s a transaction, it will wait in your Inbox to approve."
    case .waiting(let job):
      if job.state == .failed {
        return job.failureMessage ?? "Couldn’t read this."
      }
      if job.state == .proposed, !job.needsReview {
        return "Already in your register. Nothing to approve."
      }
      var line = coordinator.shortcutSummary(job, currencyFormat: model.currencyFormat) ?? "A transaction"
      line += job.proposals.count > 1 ? " and \(job.proposals.count - 1) more, waiting" : ", waiting"
      line += " in your Inbox to approve."
      if job.state == .needsYou, let message = job.failureMessage {
        line += " " + message
      }
      return line
    }
  }
}
