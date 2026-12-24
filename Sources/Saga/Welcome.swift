import AppKit
import SwiftUI

/// The first thing a new person sees: Saga says hello, and they sign up, sign in or go on without.
struct WelcomeView: View {
  static let size = CGSize(width: 480, height: 556)
  @ObservedObject var account: SagaAccount
  let goOn: () -> Void

  var body: some View {
    VStack(spacing: 28) {
      AccountFace(account: account, width: 178)
      AccountSettings(account: account, goOn: goOn).padding(.horizontal, 44)
    }
    .foregroundStyle(NotebookColor.ink)
    .frame(width: Self.size.width, height: Self.size.height, alignment: .top)
    .background(NotebookColor.sheet)
    .ignoresSafeArea()
    .background {
      Button("Close", action: goOn).keyboardShortcut("w", modifiers: .command)
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
  }
}

/// Shows the welcome once, before anything else is asked. Whoever closes it goes on without an
/// account, and isn't asked again. Settings always has the same choices.
@MainActor final class Welcome: NSObject, NSWindowDelegate {
  static let seen = "seenWelcomeV1"
  private let account: SagaAccount
  private let defaults: UserDefaults
  private let present: @MainActor (NSWindow) -> Void
  private(set) var window: NSWindow?
  /// What happens after it. Nil when nobody is being welcomed.
  private var next: (() -> Void)?
  private var began = Date()

  init(
    account: SagaAccount? = nil, defaults: UserDefaults = .standard,
    present: @escaping @MainActor (NSWindow) -> Void = Welcome.bringForward
  ) {
    self.account = account ?? .shared
    self.defaults = defaults
    self.present = present
  }

  /// Says hello to somebody new, and then goes on. Everybody else goes on right away.
  func greet(then next: @escaping () -> Void) {
    guard account.offered, !defaults.bool(forKey: Self.seen) else { return next() }
    self.next = next
    began = Date()
    Task {
      let step = await account.known()
      // Something else opened meanwhile, so this waits for another start.
      guard self.next != nil else { return }
      switch step {
      case .signedIn: finish()
      // Nobody can tell whether they have an account, so this waits for the next start.
      case .locked: finish(seen: false)
      default: open()
      }
    }
  }

  /// Something else wants to open. While somebody is being welcomed it waits, and this comes forward.
  func comesFirst() -> Bool {
    guard next != nil else { return false }
    if let window {
      present(window)
      return true
    }
    // The keychain can take its time, or wait for a password. Nobody is locked out by that.
    if began.timeIntervalSinceNow > -1 { return true }
    next = nil
    return false
  }

  func hideFromSharing(_ hidden: Bool) {
    if let window { GlassNotch.setInvisibleOnShare(hidden, on: window) }
  }

  private func open() {
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: WelcomeView.size),
      styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
    window.delegate = self
    window.title = "Saga"
    window.isReleasedWhenClosed = false
    window.titlebarAppearsTransparent = true
    window.titleVisibility = .hidden
    window.standardWindowButton(.miniaturizeButton)?.isHidden = true
    window.standardWindowButton(.zoomButton)?.isHidden = true
    window.backgroundColor = NSColor(NotebookColor.sheet)
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    let host = NSHostingView(
      rootView: WelcomeView(account: account) { [weak self] in self?.finish() })
    // Otherwise it makes room for a title bar that isn't shown.
    host.sizingOptions = []
    window.contentView = host
    window.setContentSize(WelcomeView.size)
    // Where the person is looking: they just opened Saga there.
    if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? .main {
      let room = screen.visibleFrame
      window.setFrameOrigin(
        NSPoint(x: room.midX - window.frame.width / 2, y: room.midY - window.frame.height / 2))
    }
    self.window = window
    // It can show an email address.
    hideFromSharing(Preferences.shared.invisibleOnShare)
    present(window)
  }

  static func bringForward(_ window: NSWindow) {
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }

  private func finish(seen: Bool = true) {
    guard let next else { return }
    self.next = nil
    if seen { defaults.set(true, forKey: Self.seen) }
    if let window {
      self.window = nil
      // Whoever goes on without an account doesn't get one a moment later.
      if account.step != .signedIn { account.cancel() }
      account.close()
      window.delegate = nil
      window.contentView = nil
      window.close()
    }
    next()
  }

  func windowWillClose(_ notification: Notification) { finish() }
}
