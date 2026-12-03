import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The Inbox: every batch shared to Halation, grouped by what it needs. A
/// statement or screenshot can also be imported here from Files or Photos, or
/// dropped in, as a batch that waits for approval like a share.
struct InboxListView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.displayScale) private var displayScale
  @State private var pendingDiscard: IntakeJob?
  @State private var importer = InboxImport()
  @State private var isChoosingFile = false
  @State private var isChoosingPhotos = false
  @State private var photoSelection: [PhotosPickerItem] = []
  @State private var isDropTargeted = false

  private var coordinator: IntakeCoordinator { .shared }

  /// Dragging a file in from another app is an iPad gesture, whatever the window width.
  private static var acceptsDrops: Bool { UIDevice.current.userInterfaceIdiom == .pad }

  var body: some View {
    let jobs = coordinator.jobs
    Group {
      if jobs.isEmpty {
        ContentUnavailableView {
          Label("Nothing waiting", systemImage: "tray")
        } description: {
          Text(emptyDescription)
        } actions: {
          Button("Choose File", systemImage: "folder") { isChoosingFile = true }
            .buttonStyle(.borderedProminent)
          Button("Choose Photo", systemImage: "photo.on.rectangle") { isChoosingPhotos = true }
            .buttonStyle(.bordered)
        }
        .tint(Theme.accent)
        .disabled(importer.isImporting)
      } else {
        VStack(spacing: 0) {
          List {
            section("Needs you", jobs.filter { $0.state == .needsYou })
            section("Ready to review", jobs.filter { $0.state == .proposed })
            section("Reading", jobs.filter { $0.state == .reading || $0.state == .queued })
            section("Applied", jobs.filter { $0.state == .applied })
            section("Failed", jobs.filter { $0.state == .failed })
          }
          .scrollContentBackground(.hidden)
          // The List refuses drops from other apps, even with a drop handler,
          // so on iPad a strip beside it, outside its frame, takes them.
          if Self.acceptsDrops {
            Label("Drop a PDF or image here", systemImage: "tray.and.arrow.down")
              .font(.subheadline.weight(.medium))
              .foregroundStyle(Theme.accent)
              .frame(maxWidth: .infinity, minHeight: 52)
              .background(
                Theme.accent.opacity(isDropTargeted ? 0.12 : 0),
                in: RoundedRectangle(cornerRadius: Theme.Radius.control)
              )
              .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.control)
                  .strokeBorder(Theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
              )
              .contentShape(.rect)
              .onDrop(of: [.item], isTargeted: $isDropTargeted, perform: acceptDrop)
              .padding(.horizontal, 16)
              .padding(.vertical, 8)
          }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Theme.canvas)
    .overlay {
      if isDropTargeted, jobs.isEmpty {
        RoundedRectangle(cornerRadius: 16)
          .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
          .background(Theme.accent.opacity(0.08), in: .rect(cornerRadius: 16))
          .overlay {
            Label("Drop to add to the Inbox", systemImage: "tray.and.arrow.down")
              .font(.headline)
              .foregroundStyle(Theme.accent)
          }
          .padding(12)
          .allowsHitTesting(false)
      }
    }
    .onDrop(of: [.item], isTargeted: $isDropTargeted, perform: acceptDrop)
    .navigationTitle("Inbox")
    .navigationBarTitleDisplayMode(.large)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        if importer.isImporting {
          ProgressView()
            .accessibilityLabel("Importing")
        } else {
          Menu {
            Button("Choose File", systemImage: "folder") { isChoosingFile = true }
            Button("Choose Photo", systemImage: "photo.on.rectangle") { isChoosingPhotos = true }
          } label: {
            Label("Import", systemImage: "square.and.arrow.down")
          }
        }
      }
      ToolbarItem(placement: .topBarTrailing) {
        Menu {
          Button {
            coordinator.clearApplied()
          } label: {
            Label("Clear applied", systemImage: "checkmark.circle")
          }
          .disabled(!jobs.contains { $0.state == .applied })
        } label: {
          Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Inbox options")
      }
    }
    .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.pdf, .image]) { outcome in
      if case .success(let url) = outcome {
        importer.importFiles([url], displayScale: displayScale, model: model)
      }
    }
    .photosPicker(
      isPresented: $isChoosingPhotos,
      selection: $photoSelection,
      maxSelectionCount: InboxImport.maxImages,
      matching: .images
    )
    .onChange(of: photoSelection) { _, items in
      guard !items.isEmpty else {
        return
      }
      photoSelection = []
      importer.importPhotos(items, displayScale: displayScale, model: model)
    }
    .binaryConfirm(
      "Already in Halation",
      presenting: $importer.duplicate,
      confirm: .proceed("Add Anyway"),
      message: { pending in
        Text(pending.message)
      }
    ) { pending in
      importer.addAnyway(pending, model: model)
    }
    .alert(
      "Couldn’t import",
      isPresented: Binding(get: { importer.problem != nil }, set: { if !$0 { importer.problem = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(importer.problem ?? "")
    }
    .binaryConfirm(
      "Discard this batch?",
      presenting: $pendingDiscard,
      confirm: .destructive("Discard"),
      message: { _ in
        Text("Nothing was saved.")
      }
    ) { job in
      coordinator.discard(job.id)
    }
    .task {
      coordinator.drain(model: model)
    }
  }

  private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
    importer.importDrop(providers, displayScale: displayScale, model: model)
    return true
  }

  @ViewBuilder
  private func section(_ title: String, _ jobs: [IntakeJob]) -> some View {
    if !jobs.isEmpty {
      Section(title) {
        ForEach(jobs) { job in
          // A view destination, not a value: this list is itself pushed by the
          // Accounts pane, where a value destination isn't visible to the link.
          NavigationLink {
            IntakeReviewView(jobID: job.id)
          } label: {
            IntakeJobRow(job: job, accountName: accountName(for: job))
          }
          .listRowBackground(Theme.card)
          .swipeActions(edge: .trailing, allowsFullSwipe: job.state != .applied) {
            if job.state == .applied {
              Button {
                coordinator.remove(job.id)
              } label: {
                Label("Clear", systemImage: "xmark.circle")
              }
              .tint(Theme.accent)
            } else {
              Button {
                pendingDiscard = job
              } label: {
                Label("Discard", systemImage: "trash")
              }
              .tint(Theme.cancellation)
            }
            if job.state == .failed {
              Button {
                coordinator.retry(job.id, model: model)
              } label: {
                Label("Retry", systemImage: "arrow.clockwise")
              }
              .tint(Theme.accent)
            }
          }
        }
      }
    }
  }

  private var emptyDescription: String {
    let drop = Self.acceptsDrops ? ", or drop one here" : ""
    return "Import a statement PDF, an image or a screenshot\(drop). It waits here for you to approve. You can also share one to Halation from another app."
  }

  private func accountName(for job: IntakeJob) -> String? {
    guard let id = job.accountID else {
      return nil
    }
    return model.accounts.first { $0.id == id }?.name
  }
}
