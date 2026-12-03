import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Imports a statement PDF, an image or a screenshot chosen or dropped in the
/// Inbox, the way a share does: the share extension's loader copies and hashes
/// the files, the same duplicate check runs, and the batch goes into the app
/// group inbox with "Let Halation decide". The intake coordinator then reads,
/// matches and holds it for approval. Nothing here writes to the ledger.
@MainActor
@Observable
final class InboxImport {
  /// An import that matches an earlier one, waiting on Add anyway or Cancel.
  struct Duplicate: Identifiable {
    let id = UUID()
    var sharedAt: Date
    var isWholeShare: Bool
    fileprivate var loader: ShareItemLoader
    fileprivate var items: [ShareLoadedItem]
    fileprivate var skipped: Int

    var message: String {
      let date = sharedAt.formatted(.dateTime.day().month(.abbreviated))
      return isWholeShare || items.count == 1
        ? "You added this on \(date)."
        : "You added one of these on \(date)."
    }
  }

  static let unsupportedMessage = "Halation can import a PDF or an image."
  static let tooManyMessage = "Import one PDF, or up to 10 images, at a time."
  static let saveFailedMessage = "Couldn’t import this. Try again."

  /// The share sheet's limits.
  static let maxImages = 10

  private(set) var isImporting = false
  /// Shown as an alert: why nothing (or not everything) was imported.
  var problem: String?
  /// Dismissing the prompt (Cancel) drops the copied files, unless Add Anyway took them.
  var duplicate: Duplicate? {
    didSet {
      guard let old = oldValue, old.id != duplicate?.id else {
        return
      }
      Task { [weak self] in
        if self?.addedAnyway != old.id {
          old.loader.cleanUp()
        }
      }
    }
  }
  @ObservationIgnored private var addedAnyway: UUID?

  private let store: InboxStore
  private let hashIndex: IntakeHashIndex

  init(store: InboxStore = .shared, hashIndex: IntakeHashIndex = .shared) {
    self.store = store
    self.hashIndex = hashIndex
  }

  func importFiles(_ urls: [URL], displayScale: CGFloat, model: AppModel) {
    let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
    let providers = urls.map { NSItemProvider(contentsOf: $0) ?? NSItemProvider() }
    start(providers, displayScale: displayScale, model: model) {
      scoped.forEach { $0.stopAccessingSecurityScopedResource() }
    }
  }

  func importPhotos(_ items: [PhotosPickerItem], displayScale: CGFloat, model: AppModel) {
    guard !items.isEmpty else {
      return
    }
    isImporting = true
    Task {
      var providers: [NSItemProvider] = []
      for item in items {
        let type = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .image
        if let data = try? await item.loadTransferable(type: Data.self) {
          providers.append(NSItemProvider(item: data as NSData, typeIdentifier: type.identifier))
        } else {
          providers.append(NSItemProvider())
        }
      }
      start(providers, displayScale: displayScale, model: model)
    }
  }

  /// Takes any drop: a file Halation cannot read is reported, not silently refused.
  func importDrop(_ providers: [NSItemProvider], displayScale: CGFloat, model: AppModel) {
    start(providers, displayScale: displayScale, model: model)
  }

  func addAnyway(_ pending: Duplicate, model: AppModel) {
    addedAnyway = pending.id
    duplicate = nil
    Task {
      await write(pending.items, loader: pending.loader, skipped: pending.skipped, model: model)
    }
  }

  private func start(
    _ providers: [NSItemProvider], displayScale: CGFloat, model: AppModel, finished: @escaping () -> Void = {}
  ) {
    guard !providers.isEmpty else {
      isImporting = false
      finished()
      return
    }
    isImporting = true
    Task {
      let loader = ShareItemLoader()
      let result = await loader.load(providers: providers, includesText: false, displayScale: displayScale)
      finished()
      await admit(result, loader: loader, model: model)
    }
  }

  private func admit(_ result: ShareLoadResult, loader: ShareItemLoader, model: AppModel) async {
    let items = result.items
    let refusal: String? = if items.isEmpty {
      Self.unsupportedMessage
    } else if items.count(where: { $0.kind == .pdf }) > 1 || items.count(where: { $0.kind == .image }) > Self.maxImages {
      Self.tooManyMessage
    } else if items.contains(where: \.exceedsFileLimit) {
      "Too large to import (limit \(InboxStore.maxPayloadBytes / (1024 * 1024)) MB)."
    } else if items.reduce(0, { $0 + $1.bytes }) > InboxStore.maxJobBytes {
      "Too large to import (limit \(InboxStore.maxJobBytes / (1024 * 1024)) MB in total)."
    } else {
      nil
    }
    if let refusal {
      loader.cleanUp()
      isImporting = false
      problem = refusal
      return
    }
    if let match = hashIndex.lookup(
      contentHash: ShareItemLoader.contentHash(of: items),
      sourceHashes: items.map(\.sha256),
      additional: IntakeHashIndex.Contents(pending: store.pendingEntries())
    ) {
      isImporting = false
      duplicate = Duplicate(
        sharedAt: match.sharedAt, isWholeShare: match.isWholeShare,
        loader: loader, items: items, skipped: result.unsupportedCount
      )
      return
    }
    await write(items, loader: loader, skipped: result.unsupportedCount, model: model)
  }

  private func write(_ items: [ShareLoadedItem], loader: ShareItemLoader, skipped: Int, model: AppModel) async {
    isImporting = true
    defer {
      loader.cleanUp()
      isImporting = false
    }
    let job = InboxFileWrite(
      source: .shareSheet,
      sources: ShareItemLoader.inboxSources(for: items),
      decideAccount: true,
      contentHash: ShareItemLoader.contentHash(of: items)
    )
    let store = store
    do {
      try await Task.detached { try store.write(job) }.value
    } catch {
      problem = Self.saveFailedMessage
      return
    }
    IntakeCoordinator.shared.drain(model: model)
    if skipped > 0 {
      problem = skipped == 1
        ? "1 file was skipped. \(Self.unsupportedMessage)"
        : "\(skipped) files were skipped. \(Self.unsupportedMessage)"
    }
  }
}
