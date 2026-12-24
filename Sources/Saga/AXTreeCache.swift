import AppKit
import ApplicationServices
import Carbon
import Foundation

struct AXWindowKey: Hashable, Sendable {
  let pid: pid_t
  let windowHash: UInt64
}

struct CachedAXControl: Equatable {
  let label: String
  let role: String
  let box: CGRect
  let selected: Bool?
  let expanded: Bool?
  let name: String?
  let element: AXUIElement?

  init(
    label: String,
    role: String,
    box: CGRect = .zero,
    selected: Bool? = nil,
    expanded: Bool? = nil,
    name: String? = nil,
    element: AXUIElement? = nil
  ) {
    self.label = label
    self.role = role
    self.box = box
    self.selected = selected
    self.expanded = expanded
    self.name = name
    self.element = element
  }

  init(label: String, control: NavigationControl) {
    self.label = label
    self.role = control.role.rawValue
    self.box = control.box
    self.selected = control.selected
    self.expanded = control.expanded
    self.name = control.name
    self.element = control.element
  }

  func asNavigationControl() -> NavigationControl? {
    guard let element, let navRole = NavigationRole(rawValue: role) else { return nil }
    return NavigationControl(
      element: element,
      box: box,
      role: navRole,
      selected: selected,
      expanded: expanded,
      name: name
    )
  }

  static func == (lhs: CachedAXControl, rhs: CachedAXControl) -> Bool {
    let sameElement: Bool
    switch (lhs.element, rhs.element) {
    case (nil, nil): sameElement = true
    case let (a?, b?): sameElement = CFEqual(a, b)
    default: sameElement = false
    }
    return lhs.label == rhs.label
      && lhs.role == rhs.role
      && lhs.box == rhs.box
      && lhs.selected == rhs.selected
      && lhs.expanded == rhs.expanded
      && lhs.name == rhs.name
      && sameElement
  }
}

// Event-driven Accessibility tree cache backed by AXObserver + NSWorkspace notifications.
// Invalidates immediately on UI mutations or app switches, enforces a short safety TTL,
// and strictly refuses caching for protected/excluded apps, private windows, or secure input.
@MainActor final class AXTreeCache {
  static let shared = AXTreeCache()
  nonisolated static let defaultTTL: TimeInterval = 3.0

  nonisolated static let observedNotifications: [String] = [
    kAXUIElementDestroyedNotification as String,
    kAXTitleChangedNotification as String,
    kAXValueChangedNotification as String,
    kAXFocusedUIElementChangedNotification as String,
    kAXWindowMovedNotification as String,
    kAXWindowResizedNotification as String,
    kAXLayoutChangedNotification as String,
  ]

  private struct Entry {
    let controls: [CachedAXControl]
    let bundleID: String
    let storedAt: Date
    let generation: UInt64
  }

  let ttl: TimeInterval
  let maxEntries: Int

  private var entries: [AXWindowKey: Entry] = [:]
  private var globalGeneration: UInt64 = 0
  private var pidGenerations: [pid_t: UInt64] = [:]
  private var keyGenerations: [AXWindowKey: UInt64] = [:]
  private var protectedPIDs: Set<pid_t> = []
  private var watcher: AXTreeObserverWatcher?
  private var workspaceObserver: NSObjectProtocol?

  init(ttl: TimeInterval = AXTreeCache.defaultTTL, maxEntries: Int = 32) {
    self.ttl = max(0.25, min(ttl, 10.0))
    self.maxEntries = max(4, min(maxEntries, 128))
  }

  // Deterministic 64-bit FNV-1a window fingerprint from AXUIElement + quantized bounds + title.
  static func windowHash(window: AXUIElement, bounds: CGRect, title: String? = nil) -> UInt64 {
    let axHash = UInt64(bitPattern: Int64(CFHash(window)))
    let resolvedTitle = title ?? (axValueOf(window, kAXTitleAttribute) as? String ?? "")
    return combineHash(seed: axHash, bounds: bounds, title: resolvedTitle)
  }

  static func windowHash(windowNumber: Int64, bounds: CGRect, title: String = "") -> UInt64 {
    combineHash(seed: UInt64(bitPattern: windowNumber), bounds: bounds, title: title)
  }

  private static func combineHash(seed: UInt64, bounds: CGRect, title: String) -> UInt64 {
    var hash: UInt64 = 14_695_981_039_346_656_037
    func mix(_ byte: UInt8) {
      hash ^= UInt64(byte)
      hash &*= 1_099_511_628_211
    }
    func mixInt64(_ value: Int64) {
      var v = UInt64(bitPattern: value)
      for _ in 0..<8 {
        mix(UInt8(truncatingIfNeeded: v))
        v >>= 8
      }
    }
    mixInt64(Int64(bitPattern: seed))
    mixInt64(Int64(bounds.origin.x.rounded()))
    mixInt64(Int64(bounds.origin.y.rounded()))
    mixInt64(Int64(bounds.size.width.rounded()))
    mixInt64(Int64(bounds.size.height.rounded()))
    for byte in title.utf8 {
      mix(byte)
    }
    return hash
  }

  // MARK: - Observation Lifecycle

  func startWorkspaceObservation() {
    guard workspaceObserver == nil else { return }
    workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
      Task { @MainActor [weak self] in
        guard let self else { return }
        if let previousPID = self.watcher?.pid {
          self.invalidate(pid: previousPID)
        }
        if let app {
          self.observe(app: app)
        }
      }
    }
  }

  func stopWorkspaceObservation() {
    if let workspaceObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
      self.workspaceObserver = nil
    }
  }

  func observe(
    app: NSRunningApplication,
    excludedBundleIDs: [String]? = nil
  ) {
    startWorkspaceObservation()
    let activeExcluded = excludedBundleIDs ?? Preferences.shared.excludedBundleIDs
    let pid = app.processIdentifier
    guard !app.isTerminated,
      pid != ProcessInfo.processInfo.processIdentifier,
      let bundleID = app.bundleIdentifier, !bundleID.isEmpty
    else {
      stopWatcher()
      return
    }

    if isRestrictedBundle(bundleID, excludedBundleIDs: activeExcluded)
      || IsSecureEventInputEnabled()
    {
      protectedPIDs.insert(pid)
      invalidate(pid: pid)
      stopWatcher()
      return
    }
    protectedPIDs.remove(pid)

    guard AXIsProcessTrusted() else {
      stopWatcher()
      return
    }
    if watcher?.pid == pid { return }
    stopWatcher()
    watcher = AXTreeObserverWatcher(
      pid: pid,
      notifications: Self.observedNotifications
    ) { [weak self] changedPID in
      Task { @MainActor [weak self] in
        self?.handleAXNotification(pid: changedPID)
      }
    }
  }

  func stopObserving() {
    stopWatcher()
    stopWorkspaceObservation()
  }

  private func stopWatcher() {
    watcher?.stop()
    watcher = nil
  }

  func handleAXNotification(pid: pid_t) {
    invalidate(pid: pid)
  }

  // MARK: - Monotonic Generation Counters

  func generation(for pid: pid_t) -> UInt64 {
    globalGeneration &+ (pidGenerations[pid] ?? 0)
  }

  func generation(for pid: pid_t, windowHash: UInt64) -> UInt64 {
    generation(for: AXWindowKey(pid: pid, windowHash: windowHash))
  }

  func generation(for key: AXWindowKey) -> UInt64 {
    globalGeneration
      &+ (pidGenerations[key.pid] ?? 0)
      &+ (keyGenerations[key] ?? 0)
  }

  // MARK: - Cache Read / Write / Invalidate

  func cachedControls(
    pid: pid_t,
    windowHash: UInt64,
    bundleID: String? = nil,
    windowTitle: String = "",
    isPrivate: Bool = false,
    secureInput: Bool = IsSecureEventInputEnabled(),
    excludedBundleIDs: [String]? = nil,
    now: Date = Date()
  ) -> [CachedAXControl]? {
    let activeExcluded = excludedBundleIDs ?? Preferences.shared.excludedBundleIDs
    guard !secureInput, !isPrivate, !protectedPIDs.contains(pid) else { return nil }
    if !windowTitle.isEmpty {
      guard !PrivacyFilter.isPrivateWindowTitle(windowTitle), !Sharing.sensitive(windowTitle) else {
        return nil
      }
    }
    if let resolvedBundle = resolveBundleID(explicit: bundleID, pid: pid) {
      guard !isRestrictedBundle(resolvedBundle, excludedBundleIDs: activeExcluded) else {
        invalidate(pid: pid)
        return nil
      }
    } else if bundleID != nil {
      // Explicit empty bundleID fails closed.
      return nil
    }

    let key = AXWindowKey(pid: pid, windowHash: windowHash)
    guard let entry = entries[key] else { return nil }
    if !entry.bundleID.isEmpty
      && isRestrictedBundle(entry.bundleID, excludedBundleIDs: activeExcluded)
    {
      entries.removeValue(forKey: key)
      return nil
    }
    let expectedGen = generation(for: key)
    let age = now.timeIntervalSince(entry.storedAt)
    guard entry.generation == expectedGen, age >= 0, age <= ttl else {
      entries.removeValue(forKey: key)
      return nil
    }
    return entry.controls
  }

  @discardableResult
  func store(
    controls: [CachedAXControl],
    pid: pid_t,
    windowHash: UInt64,
    bundleID: String? = nil,
    windowTitle: String = "",
    isPrivate: Bool = false,
    secureInput: Bool = IsSecureEventInputEnabled(),
    excludedBundleIDs: [String]? = nil,
    now: Date = Date()
  ) -> Bool {
    let activeExcluded = excludedBundleIDs ?? Preferences.shared.excludedBundleIDs
    let key = AXWindowKey(pid: pid, windowHash: windowHash)
    guard !secureInput, !isPrivate, !protectedPIDs.contains(pid) else {
      entries.removeValue(forKey: key)
      return false
    }
    if !windowTitle.isEmpty {
      guard !PrivacyFilter.isPrivateWindowTitle(windowTitle), !Sharing.sensitive(windowTitle) else {
        entries.removeValue(forKey: key)
        return false
      }
    }
    let resolvedBundle: String
    if let found = resolveBundleID(explicit: bundleID, pid: pid) {
      guard !isRestrictedBundle(found, excludedBundleIDs: activeExcluded) else {
        protectedPIDs.insert(pid)
        invalidate(pid: pid)
        return false
      }
      resolvedBundle = found
    } else if bundleID != nil {
      // Caller passed an empty bundle identifier: fail closed.
      entries.removeValue(forKey: key)
      return false
    } else {
      resolvedBundle = ""
    }

    // Never persist sensitive or blocked control labels inside the cache.
    let safeControls = controls.filter { control in
      !control.label.isEmpty
        && !Sharing.sensitive(control.label)
        && NavigationPolicy.risk(control.label) != .blocked
    }
    let gen = generation(for: key)
    entries[key] = Entry(
      controls: safeControls,
      bundleID: resolvedBundle,
      storedAt: now,
      generation: gen
    )
    trimIfNeeded()
    return true
  }

  @discardableResult
  func store(
    navigationControls: [String: [NavigationControl]],
    pid: pid_t,
    windowHash: UInt64,
    bundleID: String,
    windowTitle: String = "",
    isPrivate: Bool = false,
    secureInput: Bool = IsSecureEventInputEnabled(),
    excludedBundleIDs: [String]? = nil,
    now: Date = Date()
  ) -> Bool {
    var flattened = [CachedAXControl]()
    for label in navigationControls.keys.sorted() {
      for control in navigationControls[label] ?? [] {
        flattened.append(CachedAXControl(label: label, control: control))
      }
    }
    return store(
      controls: flattened,
      pid: pid,
      windowHash: windowHash,
      bundleID: bundleID,
      windowTitle: windowTitle,
      isPrivate: isPrivate,
      secureInput: secureInput,
      excludedBundleIDs: excludedBundleIDs,
      now: now
    )
  }

  func cachedNavigationControls(
    pid: pid_t,
    windowHash: UInt64,
    bundleID: String,
    windowTitle: String = "",
    isPrivate: Bool = false,
    secureInput: Bool = IsSecureEventInputEnabled(),
    excludedBundleIDs: [String]? = nil,
    now: Date = Date()
  ) -> [String: [NavigationControl]]? {
    guard let list = cachedControls(
      pid: pid,
      windowHash: windowHash,
      bundleID: bundleID,
      windowTitle: windowTitle,
      isPrivate: isPrivate,
      secureInput: secureInput,
      excludedBundleIDs: excludedBundleIDs,
      now: now
    ) else { return nil }
    var grouped = [String: [NavigationControl]]()
    for item in list {
      guard let nav = item.asNavigationControl() else { return nil }
      grouped[item.label, default: []].append(nav)
    }
    return grouped
  }

  func invalidate(pid: pid_t) {
    pidGenerations[pid] = (pidGenerations[pid] ?? 0) &+ 1
    entries = entries.filter { $0.key.pid != pid }
  }

  func invalidate(pid: pid_t, windowHash: UInt64) {
    let key = AXWindowKey(pid: pid, windowHash: windowHash)
    keyGenerations[key] = (keyGenerations[key] ?? 0) &+ 1
    entries.removeValue(forKey: key)
  }

  func invalidateAll() {
    globalGeneration &+= 1
    entries.removeAll()
    protectedPIDs.removeAll()
  }

  // MARK: - Helpers

  private func resolveBundleID(explicit: String?, pid: pid_t) -> String? {
    if let explicit {
      let trimmed = explicit.trimmingCharacters(in: .whitespacesAndNewlines)
      return trimmed.isEmpty ? nil : trimmed
    }
    if let running = NSRunningApplication(processIdentifier: pid),
      let id = running.bundleIdentifier, !id.isEmpty
    {
      return id
    }
    return nil
  }

  private func isRestrictedBundle(
    _ bundleID: String, excludedBundleIDs: [String] = []
  ) -> Bool {
    Sharing.protectedApp(bundleID)
      || PrivacyFilter.isExcludedBundle(bundleID, customExcluded: excludedBundleIDs)
  }

  private func trimIfNeeded() {
    guard entries.count > maxEntries else { return }
    let sortedKeys = entries.sorted { $0.value.storedAt < $1.value.storedAt }.map(\.key)
    for key in sortedKeys.prefix(entries.count - maxEntries) {
      entries.removeValue(forKey: key)
    }
  }
}

// Owns a single process AXObserver registered on the main run loop for UI mutation events.
private final class AXTreeObserverWatcher {
  let pid: pid_t
  private var observer: AXObserver?
  private var appElement: AXUIElement?
  private let notifications: [String]
  private let onMutation: (pid_t) -> Void

  init?(pid: pid_t, notifications: [String], onMutation: @escaping (pid_t) -> Void) {
    self.pid = pid
    self.notifications = notifications
    self.onMutation = onMutation
    var created: AXObserver?
    let callback: AXObserverCallback = { _, _, _, refcon in
      guard let refcon else { return }
      let watcher = Unmanaged<AXTreeObserverWatcher>.fromOpaque(refcon).takeUnretainedValue()
      watcher.onMutation(watcher.pid)
    }
    guard AXObserverCreate(pid, callback, &created) == .success, let created else {
      return nil
    }
    let appElement = AXUIElementCreateApplication(pid)
    let refcon = Unmanaged.passUnretained(self).toOpaque()
    for name in notifications {
      AXObserverAddNotification(created, appElement, name as CFString, refcon)
    }
    let source = AXObserverGetRunLoopSource(created)
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    self.observer = created
    self.appElement = appElement
  }

  func stop() {
    guard let observer else { return }
    if let appElement {
      for name in notifications {
        AXObserverRemoveNotification(observer, appElement, name as CFString)
      }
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
