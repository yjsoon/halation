import SwiftUI
import UIKit

/// Settings > Privacy > "Hide in app switcher": while a scene is inactive or in
/// the background, a window above everything in it, sheets and alerts
/// included, shows the brand mark instead of balances and transactions, so
/// the app switcher snapshot holds no financial content. Returning removes
/// the window; the screen underneath never changed and nothing asks to unlock.
@MainActor
@Observable
final class PrivacyCover {
  static let shared = PrivacyCover()
  static let enabledKey = "HowMuch.privacyCover.enabled"

  private(set) var isEnabled: Bool

  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private var windows: [ObjectIdentifier: UIWindow] = [:]
  @ObservationIgnored private var observers: [NSObjectProtocol] = []

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    // On unless the user turned it off: a finance app should not leave its
    // ledger in the app switcher by default.
    isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
  }

  func applyEnabledPreference(_ enabled: Bool) {
    guard enabled != isEnabled else { return }
    isEnabled = enabled
    defaults.set(enabled, forKey: Self.enabledKey)
    if !enabled {
      for scene in Array(windows.keys) { uncover(scene, animated: false) }
    }
  }

  /// Observes every scene, including ones that connect later: iPad windows
  /// and each display of a multi-display iPhone are separate scenes.
  func start() {
    guard observers.isEmpty else { return }
    let center = NotificationCenter.default
    // The snapshot is taken right after the scene enters the background, so
    // covering must happen synchronously on these posts, not in a later task.
    for name in [UIScene.willDeactivateNotification, UIScene.didEnterBackgroundNotification] {
      observers.append(center.addObserver(forName: name, object: nil, queue: .main) { note in
        MainActor.assumeIsolated {
          guard let scene = note.object as? UIWindowScene else { return }
          PrivacyCover.shared.cover(scene)
        }
      })
    }
    observers.append(center.addObserver(forName: UIScene.didActivateNotification, object: nil, queue: .main) { note in
      MainActor.assumeIsolated {
        guard let scene = note.object as? UIScene else { return }
        PrivacyCover.shared.uncover(ObjectIdentifier(scene), animated: true)
      }
    })
    observers.append(center.addObserver(forName: UIScene.didDisconnectNotification, object: nil, queue: .main) { note in
      MainActor.assumeIsolated {
        guard let scene = note.object as? UIScene else { return }
        PrivacyCover.shared.uncover(ObjectIdentifier(scene), animated: false)
      }
    })
  }

  private func cover(_ scene: UIWindowScene) {
    let id = ObjectIdentifier(scene)
    guard isEnabled, scene.session.role == .windowApplication else { return }
    if let window = windows[id] {
      // A fade-out still running when the scene deactivates again.
      window.layer.removeAllAnimations()
      window.alpha = 1
      return
    }
    let window = UIWindow(windowScene: scene)
    window.windowLevel = .alert + 1
    let host = UIHostingController(rootView: PrivacyCoverView())
    host.view.backgroundColor = UIColor(PrivacyCoverView.paper)
    window.rootViewController = host
    window.accessibilityElementsHidden = true
    // Touches during the fade-out reach the app underneath.
    window.isUserInteractionEnabled = false
    // Shown without makeKey: the app's own window keeps key status, focus
    // and first responder, so returning lands exactly where the user was.
    window.isHidden = false
    windows[id] = window
  }

  private func uncover(_ id: ObjectIdentifier, animated: Bool) {
    guard let window = windows[id] else { return }
    let remove = { [weak self] in
      guard self?.windows[id] === window else { return }
      window.isHidden = true
      self?.windows[id] = nil
    }
    guard animated, !UIAccessibility.isReduceMotionEnabled else {
      remove()
      return
    }
    UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState]) {
      window.alpha = 0
    } completion: { finished in
      if finished { remove() }
    }
  }
}

/// The Welcome screen without its buttons: the wordmark on the web front
/// page's paper, the landscape across the full width below it.
private struct PrivacyCoverView: View {
  static let paper = Color(light: 0xF8F4EE, dark: 0x1C161C)
  private let ink = Color(light: 0x231D1F, dark: 0xF3EAEC)

  var body: some View {
    GeometryReader { geometry in
      VStack(spacing: 0) {
        Spacer(minLength: 0)
        Text("Halation")
          .font(.custom(CardType.serifItalic, size: 76, relativeTo: .largeTitle))
          .tracking(-2)
          .lineLimit(1)
          .minimumScaleFactor(0.4)
          .foregroundStyle(ink)
          .padding(.horizontal, 28)
        Spacer(minLength: 24)
        // Right anchoring keeps the sun in view on narrow screens; the fade
        // blends the sky into either paper, as on Welcome.
        Image("WelcomeLandscape")
          .resizable()
          .scaledToFill()
          .frame(width: geometry.size.width, height: geometry.size.height * 0.55, alignment: .bottomTrailing)
          .clipped()
          .mask {
            LinearGradient(stops: [
              .init(color: .clear, location: 0),
              .init(color: .black, location: 0.35),
            ], startPoint: .top, endPoint: .bottom)
          }
      }
    }
    .background(Self.paper)
    .ignoresSafeArea()
  }
}
