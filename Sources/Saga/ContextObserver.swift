import AppKit
import ApplicationServices
import Carbon
import Foundation

// Opt-in foreground Accessibility text observer for Saga's hybrid memory.
// Strictly inert unless `configure(optIn: true, ...)` is called. Never captures
// screenshots, passwords, secure fields, protected/excluded apps, or private windows.
@MainActor final class ContextObserver {
  private let store: ContextStore
  let prefetch: ContextPrefetch
  private(set) var isEnabled = false
  private(set) var excludedBundleIDs: [String] = []
  private var workspaceObserver: NSObjectProtocol?
  private var focusWatcher: AXFocusWatcher?
  private var captureTask: Task<Void, Never>?
  private var lastCaptureAt: ContinuousClock.Instant?
  private let minCaptureInterval: Duration

  init(
    store: ContextStore = .shared,
    prefetch: ContextPrefetch? = nil,
    minCaptureInterval: Duration = .milliseconds(800)
  ) {
    self.store = store
    self.prefetch = prefetch ?? ContextPrefetch(store: store)
    self.minCaptureInterval = minCaptureInterval
  }

  func configure(optIn: Bool, excludedBundleIDs: [String] = [], observeSystem: Bool = true) {
    self.excludedBundleIDs = excludedBundleIDs
    prefetch.setExcludedBundleIDs(excludedBundleIDs)
    if optIn {
      let wasEnabled = isEnabled
      isEnabled = true
      if observeSystem {
        if !wasEnabled {
          startObserving()
        }
        captureForegroundIfAllowed(force: true)
      }
    } else {
      isEnabled = false
      stopObserving()
      prefetch.clearHotRing()
    }
  }

  func stopObserving() {
    if let workspaceObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
      self.workspaceObserver = nil
    }
    focusWatcher?.stop()
    focusWatcher = nil
    captureTask?.cancel()
    captureTask = nil
  }

  private func startObserving() {
    guard workspaceObserver == nil else { return }
    workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      Task { @MainActor [weak self] in
        guard let self, self.isEnabled else { return }
        if let app {
          self.attachFocusWatcher(to: app)
        }
        self.captureForegroundIfAllowed(force: true)
      }
    }
    if let front = NSWorkspace.shared.frontmostApplication {
      attachFocusWatcher(to: front)
    }
  }

  private func attachFocusWatcher(to app: NSRunningApplication) {
    guard isEnabled, AXIsProcessTrusted(),
      !app.isTerminated,
      app.processIdentifier != ProcessInfo.processInfo.processIdentifier
    else {
      focusWatcher?.stop()
      focusWatcher = nil
      return
    }
    if focusWatcher?.pid == app.processIdentifier { return }
    focusWatcher?.stop()
    focusWatcher = AXFocusWatcher(pid: app.processIdentifier) { [weak self] in
      Task { @MainActor [weak self] in
        self?.captureForegroundIfAllowed(force: false)
      }
    }
  }

  // Called on app activation or AX focus change. Enforces opt-in and runs
  // PrivacyFilter BEFORE extracting lightweight AX text or breadcrumbs.
  func captureForegroundIfAllowed(force: Bool = false) {
    guard isEnabled else { return }
    guard AXIsProcessTrusted() else { return }
    if !force, let lastCaptureAt, lastCaptureAt.duration(to: .now) < minCaptureInterval {
      return
    }
    guard let app = NSWorkspace.shared.frontmostApplication,
      !app.isTerminated,
      app.activationPolicy == .regular,
      app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
      let bundleID = app.bundleIdentifier, !bundleID.isEmpty
    else { return }

    // Hard privacy check BEFORE touching the app's Accessibility tree.
    guard !IsSecureEventInputEnabled(),
      PrivacyFilter.shouldCapture(
        bundleID: bundleID,
        windowTitle: "",
        isPrivate: false,
        secureInput: false,
        excludedBundleIDs: excludedBundleIDs
      )
    else {
      prefetch.updateActiveFocus(nil)
      return
    }

    let appRoot = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(appRoot, 0.2)
    guard let window = child(appRoot, kAXFocusedWindowAttribute) else { return }
    let windowTitle = (axValueOf(window, kAXTitleAttribute) as? String ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)

    guard PrivacyFilter.shouldCaptureForeground(
      app: app,
      window: window,
      windowTitle: windowTitle,
      excludedBundleIDs: excludedBundleIDs,
      // Remembering nothing is better than remembering a private window.
      whenSlow: false
    ) else {
      prefetch.updateActiveFocus(nil)
      return
    }

    let focus = extractFocusedBreadcrumb(appRoot: appRoot)
    let rawDoc = axValueOf(window, kAXDocumentAttribute)
    let rawURL = (rawDoc as? URL)?.absoluteString ?? (rawDoc as? String) ?? ""
    let cleanURL = PrivacyFilter.sanitizeURLOrPath(rawURL) ?? ""
    let rawBody = extractLightweightText(from: window, pid: app.processIdentifier)
    guard let cleanBody = PrivacyFilter.sanitizeText(rawBody, maxLength: 6_000) else {
      return
    }
    guard isEnabled, !IsSecureEventInputEnabled() else { return }

    lastCaptureAt = .now
    let appName = app.localizedName ?? bundleID
    let now = Int64(Date().timeIntervalSince1970)
    captureTask?.cancel()
    captureTask = Task { [weak self] in
      guard let self else { return }
      _ = try? await self.ingestObservedSnapshot(
        bundleID: bundleID,
        appName: appName,
        windowTitle: windowTitle,
        urlOrPath: cleanURL,
        focusedName: focus.name,
        focusedRole: focus.role,
        focusedPath: focus.path,
        body: cleanBody,
        isPrivate: false,
        secureInput: IsSecureEventInputEnabled(),
        timestamp: now
      )
    }
  }

  // Testable ingestion path shared by live AX observation and unit tests.
  // Guarantees no write occurs when opt-in is false or PrivacyFilter blocks.
  @discardableResult
  func ingestObservedSnapshot(
    bundleID: String,
    appName: String,
    windowTitle: String,
    urlOrPath: String = "",
    focusedName: String = "",
    focusedRole: String = "",
    focusedPath: String = "",
    body: String,
    isPrivate: Bool = false,
    secureInput: Bool = IsSecureEventInputEnabled(),
    timestamp: Int64 = Int64(Date().timeIntervalSince1970)
  ) async throws -> (id: String, deduplicated: Bool)? {
    guard isEnabled else { return nil }
    guard PrivacyFilter.shouldCapture(
      bundleID: bundleID,
      windowTitle: windowTitle,
      isPrivate: isPrivate,
      secureInput: secureInput,
      excludedBundleIDs: excludedBundleIDs
    ) else {
      prefetch.updateActiveFocus(nil)
      return nil
    }
    guard let cleanBody = PrivacyFilter.sanitizeText(body, maxLength: 6_000) else {
      return nil
    }
    let cleanURL = urlOrPath.isEmpty ? "" : (PrivacyFilter.sanitizeURLOrPath(urlOrPath) ?? "")
    let cleanFocusedName = focusedName.isEmpty
      ? "" : (PrivacyFilter.sanitizeText(focusedName, maxLength: 240) ?? "")
    let cleanFocusedRole = focusedRole.isEmpty
      ? "" : (PrivacyFilter.sanitizeText(focusedRole, maxLength: 120) ?? "")
    let cleanFocusedPath = focusedPath.isEmpty
      ? "" : (PrivacyFilter.sanitizeText(focusedPath, maxLength: 400) ?? "")

    let snapshot = ContextSnapshot(
      appBundle: bundleID,
      appName: appName,
      windowTitle: windowTitle,
      urlOrPath: cleanURL,
      focusedName: cleanFocusedName,
      focusedRole: cleanFocusedRole,
      focusedPath: cleanFocusedPath,
      body: cleanBody,
      capturedAt: timestamp,
      lastSeenAt: timestamp
    )
    let recorded = try await store.recordSnapshot(snapshot)
    // Re-check opt-in, cancellation, and live exclusions after the async DB write
    // so an in-flight capture can never repopulate L0/L1 RAM after opt-out or exclusion.
    guard isEnabled, !Task.isCancelled,
      !PrivacyFilter.isExcludedBundle(bundleID, customExcluded: excludedBundleIDs)
    else {
      return nil
    }
    prefetch.recordActiveContext(
      snapshotID: recorded.id,
      appBundle: snapshot.appBundle,
      appName: snapshot.appName,
      windowTitle: snapshot.windowTitle,
      urlOrPath: snapshot.urlOrPath,
      focusedName: snapshot.focusedName,
      focusedRole: snapshot.focusedRole,
      focusedPath: snapshot.focusedPath,
      summary: cleanBody,
      now: timestamp
    )
    prefetch.triggerSpeculativePrefetch(
      query: windowTitle,
      activeAppBundle: snapshot.appBundle,
      activeWindowTitle: snapshot.windowTitle,
      excludedBundleIDs: excludedBundleIDs
    )
    return recorded
  }

  // MARK: - Lightweight AX Extraction Helpers

  private func extractFocusedBreadcrumb(appRoot: AXUIElement) -> (
    name: String, role: String, path: String
  ) {
    guard let focused = child(appRoot, kAXFocusedUIElementAttribute) else {
      return ("", "", "")
    }
    // Never inspect secure text inputs.
    if (axValueOf(focused, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole {
      return ("", "", "")
    }
    let role = (axValueOf(focused, kAXRoleAttribute) as? String ?? "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let rawName = [
      kAXTitleAttribute,
      kAXDescriptionAttribute,
      kAXPlaceholderValueAttribute,
      kAXIdentifierAttribute,
    ]
    .compactMap { axValueOf(focused, $0) as? String }
    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    .first(where: { !$0.isEmpty }) ?? ""

    var segments = [String]()
    var cursor: AXUIElement? = focused
    for _ in 0..<6 {
      guard let node = cursor else { break }
      let nodeRole = (axValueOf(node, kAXRoleAttribute) as? String ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      let nodeTitle = (axValueOf(node, kAXTitleAttribute) as? String ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      if !nodeRole.isEmpty {
        if !nodeTitle.isEmpty && nodeTitle.count <= 32 {
          segments.append("\(nodeRole)(\(nodeTitle))")
        } else {
          segments.append(nodeRole)
        }
      }
      if nodeRole == kAXWindowRole || nodeRole == kAXApplicationRole { break }
      cursor = child(node, kAXParentAttribute)
    }
    let path = segments.reversed().joined(separator: " > ")
    return (rawName, role, path)
  }

  private func extractLightweightText(from window: AXUIElement, pid: pid_t) -> String {
    var snippets = [String]()
    var totalChars = 0
    var remaining = 120
    let maxChars = 4_000

    func appendPiece(_ text: String) {
      let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      if snippets.last == trimmed { return }
      let remainingBudget = maxChars - totalChars
      guard remainingBudget > 0 else { return }
      let slice = trimmed.count <= remainingBudget ? trimmed : String(trimmed.prefix(remainingBudget))
      snippets.append(slice)
      totalChars += slice.count + 1
    }

    func walk(_ node: AXUIElement, depth: Int) {
      guard depth < 10, remaining > 0, totalChars < maxChars else { return }
      remaining -= 1
      var owner: pid_t = 0
      guard AXUIElementGetPid(node, &owner) == .success, owner == pid else { return }
      if (axValueOf(node, kAXSubroleAttribute) as? String) == kAXSecureTextFieldSubrole { return }
      if axValueOf(node, "AXHidden") as? Bool == true { return }
      if axValueOf(node, "AXVisible") as? Bool == false { return }

      let role = axValueOf(node, kAXRoleAttribute) as? String ?? ""
      if role == kAXStaticTextRole || role == kAXTextAreaRole || role == kAXTextFieldRole {
        if let value = axValueOf(node, kAXValueAttribute) as? String {
          appendPiece(value)
        } else if let title = axValueOf(node, kAXTitleAttribute) as? String {
          appendPiece(title)
        }
      } else if role == "AXHeading" || role == "AXLink" || role == kAXButtonRole {
        if let title = axValueOf(node, kAXTitleAttribute) as? String {
          appendPiece(title)
        } else if let desc = axValueOf(node, kAXDescriptionAttribute) as? String {
          appendPiece(desc)
        }
      }

      guard let children = axValueOf(node, kAXChildrenAttribute) as? [AXUIElement] else { return }
      for childNode in children.prefix(24) {
        if remaining <= 0 || totalChars >= maxChars { break }
        walk(childNode, depth: depth + 1)
      }
    }

    walk(window, depth: 0)
    return snippets.joined(separator: "\n")
  }
}

// Manages an AXObserver bound to a single foreground process on the main run loop.
private final class AXFocusWatcher {
  let pid: pid_t
  private var observer: AXObserver?
  private var appElement: AXUIElement?
  private let onChange: () -> Void

  init?(pid: pid_t, onChange: @escaping () -> Void) {
    self.pid = pid
    self.onChange = onChange
    var created: AXObserver?
    let callback: AXObserverCallback = { _, _, _, refcon in
      guard let refcon else { return }
      let watcher = Unmanaged<AXFocusWatcher>.fromOpaque(refcon).takeUnretainedValue()
      watcher.onChange()
    }
    guard AXObserverCreate(pid, callback, &created) == .success, let created else {
      return nil
    }
    let appElement = AXUIElementCreateApplication(pid)
    let refcon = Unmanaged.passUnretained(self).toOpaque()
    AXObserverAddNotification(
      created, appElement, kAXFocusedUIElementChangedNotification as CFString, refcon
    )
    AXObserverAddNotification(
      created, appElement, kAXFocusedWindowChangedNotification as CFString, refcon
    )
    let source = AXObserverGetRunLoopSource(created)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    self.observer = created
    self.appElement = appElement
  }

  func stop() {
    guard let observer else { return }
    if let appElement {
      AXObserverRemoveNotification(
        observer, appElement, kAXFocusedUIElementChangedNotification as CFString
      )
      AXObserverRemoveNotification(
        observer, appElement, kAXFocusedWindowChangedNotification as CFString
      )
    }
    let source = AXObserverGetRunLoopSource(observer)
    CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
    self.observer = nil
    self.appElement = nil
  }

  deinit {
    stop()
  }
}
