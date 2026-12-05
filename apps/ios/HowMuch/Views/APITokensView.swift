import SwiftUI
import UIKit

/// Settings → Server → API tokens: the personal tokens that let scripts and
/// other apps use this account, as on the web's API tokens page. A new
/// token's value is shown once, until the user says it is saved.
struct APITokensView: View {
  /// The signed-in server session. Never the on-device engine: local mode has
  /// no server to issue tokens for.
  let settings: APISettings

  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var load: Load = .loading
  @State private var name = ""
  @State private var created: CreatedPersonalAPIToken?
  @State private var didCopy = false
  @State private var isCreating = false
  @State private var confirmingRevoke: PersonalAPIToken?
  @State private var revokingID: String?
  @State private var errorMessage: String?

  private enum Load: Equatable {
    case loading
    case loaded([PersonalAPIToken])
    case failed(String)
  }

  /// The server limits a token name to 64 characters.
  private static let nameLimit = 64

  private var client: APIClient { APIClient(settings: settings) }
  private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var isBusy: Bool { isCreating || revokingID != nil }

  private var tokens: [PersonalAPIToken] {
    if case .loaded(let tokens) = load { return tokens }
    return []
  }

  var body: some View {
    let active = tokens.filter { $0.revokedAt == nil }
    let revoked = tokens.filter { $0.revokedAt != nil }
    Form {
      Section {
        LabeledContent("Base URL") {
          Text("\(settings.trimmedBaseURL)/v1")
            .textSelection(.enabled)
        }
        if let documentationURL = URL(string: "\(settings.trimmedBaseURL)/docs") {
          Link("API documentation", destination: documentationURL)
        }
      } footer: {
        Text("Tokens let scripts and other apps read and change your records with your plan permissions. They work until you revoke them.")
      }

      if let created {
        revealSection(created)
      } else {
        createSection
      }

      if let errorMessage {
        Section {
          Text(errorMessage)
            .foregroundStyle(Theme.outflow)
            .accessibilityIdentifier("api-token-error")
        }
      }

      Section {
        switch load {
        case .loading:
          HStack {
            Text("Loading tokens…")
            Spacer()
            ProgressView()
          }
        case .failed(let message):
          Text(message)
            .foregroundStyle(Theme.outflow)
          Button("Try again") {
            Task { await reload() }
          }
        case .loaded:
          if active.isEmpty {
            Text("No active tokens. Create one when an app needs direct access to Halation.")
              .foregroundStyle(.secondary)
          }
          ForEach(active) { token in
            activeRow(token)
          }
        }
      } header: {
        Text("Active tokens")
      }

      if !revoked.isEmpty {
        Section {
          DisclosureGroup("Revoked tokens (\(revoked.count))") {
            ForEach(revoked) { token in
              VStack(alignment: .leading, spacing: 2) {
                Text(token.name)
                Text("Revoked \(Self.timestamp(token.revokedAt ?? token.createdAt))")
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
              }
              .accessibilityElement(children: .combine)
            }
          }
        }
      }
    }
    .navigationTitle("API tokens")
    .navigationBarTitleDisplayMode(.inline)
    // Leaving would lose the only copy of a new token, so going back and
    // swiping the sheet away wait for "I’ve saved it".
    .navigationBarBackButtonHidden(created != nil)
    .interactiveDismissDisabled(created != nil)
    .task {
      await reload()
    }
    .binaryConfirm(
      "Revoke this token?",
      presenting: $confirmingRevoke,
      confirm: .destructive("Revoke"),
      message: { token in
        Text("Anything using “\(token.name)” loses access straight away. This can’t be undone.")
      }
    ) { token in
      revoke(token)
    }
  }

  private var createSection: some View {
    Section {
      TextField("Token name", text: $name, prompt: Text("OpenClaw on home server"))
        .autocorrectionDisabled()
        .submitLabel(.done)
        .onSubmit(create)
        .onChange(of: name) { _, value in
          if value.count > Self.nameLimit {
            name = String(value.prefix(Self.nameLimit))
          }
        }
        .accessibilityIdentifier("api-token-name")
      Button {
        create()
      } label: {
        HStack {
          Text("Create token")
          Spacer()
          if isCreating {
            ProgressView()
          }
        }
      }
      .disabled(isBusy || trimmedName.isEmpty)
      .accessibilityIdentifier("api-token-create")
    } header: {
      Text("New token")
    } footer: {
      Text("Name it after the app or device that will use it.")
    }
  }

  private func revealSection(_ created: CreatedPersonalAPIToken) -> some View {
    Section {
      Text(created.value)
        .font(.callout.monospaced())
        .textSelection(.enabled)
        .accessibilityLabel("New token for \(created.token.name)")
        .accessibilityValue(created.value)
        .accessibilityIdentifier("api-token-value")
      Button {
        UIPasteboard.general.string = created.value
        didCopy = true
      } label: {
        Label(didCopy ? "Copied" : "Copy token", systemImage: didCopy ? "checkmark" : "doc.on.doc")
      }
      .accessibilityIdentifier("api-token-copy")
      Button("I’ve saved it") {
        self.created = nil
        didCopy = false
      }
      .accessibilityIdentifier("api-token-saved")
    } header: {
      Text("Save this token now")
    } footer: {
      Text("Shown once. Halation keeps only its fingerprint, so “\(created.token.name)” can’t be shown again after this.")
    }
  }

  /// The name and date keep the row's width at accessibility sizes, with
  /// Revoke on its own line below them.
  private func activeRow(_ token: PersonalAPIToken) -> some View {
    let stacks = dynamicTypeSize.isAccessibilitySize
    let layout = stacks
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
      : AnyLayout(HStackLayout(spacing: 12))
    return layout {
      VStack(alignment: .leading, spacing: 2) {
        Text(token.name)
          .foregroundStyle(Theme.textPrimary)
        Text("Created \(Self.timestamp(token.createdAt))")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      .accessibilityElement(children: .combine)
      if !stacks {
        Spacer(minLength: 8)
      }
      if revokingID == token.id {
        ProgressView()
      } else {
        Button("Revoke", role: .destructive) {
          confirmingRevoke = token
        }
        .buttonStyle(.borderless)
        .disabled(isBusy)
        .accessibilityLabel("Revoke \(token.name)")
        .accessibilityIdentifier("api-token-revoke-\(token.id)")
      }
    }
  }

  private static func timestamp(_ seconds: Int) -> String {
    Date(timeIntervalSince1970: TimeInterval(seconds)).formatted(date: .abbreviated, time: .shortened)
  }

  private func reload() async {
    do {
      load = .loaded(try await client.fetchPersonalAPITokens())
    } catch {
      // Keep a list that already loaded; only a first load shows the failure.
      if case .loaded = load {
        errorMessage = error.localizedDescription
      } else {
        load = .failed(error.localizedDescription)
      }
    }
  }

  private func create() {
    let tokenName = trimmedName
    guard !isBusy, !tokenName.isEmpty else { return }
    isCreating = true
    errorMessage = nil
    Task {
      do {
        let result = try await client.createPersonalAPIToken(name: tokenName)
        created = result
        didCopy = false
        name = ""
        // The server lists newest first.
        load = .loaded([result.token] + tokens)
      } catch {
        errorMessage = error.localizedDescription
      }
      isCreating = false
    }
  }

  private func revoke(_ token: PersonalAPIToken) {
    guard !isBusy else { return }
    revokingID = token.id
    errorMessage = nil
    Task {
      do {
        let revoked = try await client.revokePersonalAPIToken(id: token.id)
        load = .loaded(tokens.map { $0.id == revoked.id ? revoked : $0 })
        if created?.token.id == revoked.id {
          created = nil
          didCopy = false
        }
      } catch {
        errorMessage = error.localizedDescription
      }
      revokingID = nil
    }
  }
}
