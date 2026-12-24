import Foundation

// Only fixed descriptions of locally verified effects may enter the task
// library. There is no field for a prompt, screen label, model reply or URL.
enum TaskEffect: String, Sendable, CaseIterable {
  case inspectControls, inspectInputs, observe, openApp, openPage, makeWorkbook, openWorkbook
  case expandOptions, chooseControl, chooseTab, openClearDialog, clearDrawing, removeSelection
  case scrollDown, scrollUp, movePointer, focusField, select, adjustValue, check, uncheck
  case shortcut, minimize, restore, enterFullScreen, leaveFullScreen, maximize, arrange
  case volume, brightness
  case revealMenu, collapse, navigate, editDrawing

  var label: String {
    switch self {
    case .inspectControls: "Found available controls"
    case .inspectInputs: "Checked available inputs"
    case .observe: "Checked the window"
    case .openApp: "Brought an app to the front"
    case .openPage: "Opened a website"
    case .makeWorkbook: "Created a spreadsheet"
    case .openWorkbook: "Opened the new spreadsheet"
    case .expandOptions: "Revealed more options"
    case .chooseControl: "Selected a control"
    case .chooseTab: "Switched tabs"
    case .openClearDialog: "Opened the clear dialog"
    case .clearDrawing: "Cleared the drawing"
    case .removeSelection: "Removed the selected object"
    case .scrollDown: "Scrolled down"
    case .scrollUp: "Scrolled up"
    case .movePointer: "Moved the pointer"
    case .focusField: "Focused a field"
    case .select: "Changed the selection"
    case .adjustValue: "Adjusted a value"
    case .check: "Checked a box"
    case .uncheck: "Unchecked a box"
    case .shortcut: "Used a keyboard shortcut"
    case .minimize: "Minimized a window"
    case .restore: "Restored a window"
    case .enterFullScreen: "Entered full screen"
    case .leaveFullScreen: "Exited full screen"
    case .maximize: "Maximized a window"
    case .arrange: "Arranged a window"
    case .volume: "Changed the volume"
    case .brightness: "Changed the brightness"
    case .revealMenu: "Opened a menu"
    case .collapse: "Collapsed a control"
    case .navigate: "Opened a destination"
    case .editDrawing: "Edited a drawing"
    }
  }

  var inspection: Bool {
    self == .observe || self == .inspectControls || self == .inspectInputs
  }

  // A method conveys a sequence of available actions, never a shortcut
  // chord, a target, a position, an instruction to approve, or a previous ID.
  var reusable: Bool {
    switch self {
    case .inspectControls, .inspectInputs, .observe, .expandOptions, .chooseControl, .chooseTab,
      .openClearDialog, .clearDrawing, .scrollDown, .scrollUp, .movePointer, .focusField,
      .select, .adjustValue, .check, .uncheck, .shortcut, .revealMenu, .collapse, .navigate:
      true
    default: false
    }
  }
}

struct TaskRecord: Equatable, Identifiable, Sendable {
  enum Outcome: String, Sendable {
    case verified, changed, target, focus, scroll, model, connection, permission, limited,
      unverified, stalled
    var description: String {
      switch self {
      case .verified: "Verified"
      case .changed: "The controls changed before the next step."
      case .target: "Saga couldn’t identify one available target."
      case .focus: "The active window changed."
      case .scroll: "Saga couldn’t verify the scroll."
      case .model: "The model didn’t return a usable step."
      case .connection: "The model request didn’t complete."
      case .permission: "The required access wasn’t available."
      case .limited: "The task ended before the goal could be verified."
      case .stalled: "The same steps repeated without progress."
      case .unverified: "Saga couldn’t verify the result."
      }
    }

    init?(failure: Stop) {
      switch failure {
      case .sensitive, .cancelled, .unsafeRequest, .unsafeResponse, .manual,
        .privateWindow, .privateAddress, .privateUnverified, .keyUnavailable, .notConfigured:
        return nil
      case .changed: self = .changed
      case .noProgress: self = .stalled
      case .focus: self = .focus
      case .noTarget, .coveredTarget, .appAmbiguous, .appUnavailable, .appTarget, .drawingControl,
        .drawingTools,
        .siteName, .noRecentWindow, .noMinimizedWindow, .multipleMinimized, .inputUnavailable:
        self = .target
      case .scrollAmbiguous, .scrollArea, .scrollLimit, .scrollRequest, .scrollUnverified:
        self = .scroll
      case .model, .providerJSON, .providerEnvelope, .providerIncomplete, .providerRefused,
        .invalidInstruction, .invalidJSON:
        self = .model
      case .timeout, .network, .paymentRequired, .rateLimit, .providerRejected: self = .connection
      case .screen, .needsDisplay, .control: self = .permission
      case .blocked, .unsupported, .uncertain: self = .limited
      default: self = .unverified
      }
    }
  }

  let id: UUID
  let updated: Int64
  let outcome: Outcome
  let steps: [TaskEffect]
  let reusable: Bool
  let earlier: Int

  var verified: Bool { outcome == .verified }
  var title: String {
    guard verified else { return "Task stopped" }
    if steps.suffix(2) == [.makeWorkbook, .openWorkbook] {
      return "Created and opened a spreadsheet"
    }
    if steps.suffix(2) == [.leaveFullScreen, .minimize] {
      return "Exited full screen and minimized a window"
    }
    if steps.suffix(2) == [.restore, .enterFullScreen] { return "Restored a full-screen window" }
    return steps.last(where: { !$0.inspection })?.label ?? "Task completed"
  }
  var path: String {
    (earlier > 0 ? "\(earlier) earlier steps → " : "") + steps.map(\.label).joined(separator: " → ")
  }
  var detail: String {
    if !verified {
      return outcome.description
    }
    let total = steps.count + earlier
    return total > 1 ? "\(total) verified steps" : "Verified on this Mac"
  }

  static func canReuse(_ steps: [TaskEffect]) -> Bool {
    (2...8).contains(steps.count) && steps.allSatisfy(\.reusable)
      && steps.last?.inspection == false && steps.last != .openClearDialog
  }
}

// Collect evidence at the Mac verification sites. Planning an operation or
// dispatching an input is insufficient. New traces belong to one task only.
struct TaskTrace: Sendable {
  let id = UUID()
  private(set) var steps: [TaskEffect] = []
  private(set) var earlier = 0
  private(set) var excluded = false
  private(set) var reviewed = false

  mutating func exclude() {
    excluded = true
    steps.removeAll()
  }

  mutating func record(_ effect: TaskEffect) {
    guard !excluded else { return }
    if effect.inspection && steps.last == effect { return }
    // Keep a bounded tail for the optional local record. A truncated
    // path must never be offered to the model as a reusable method.
    if steps.count == 36 {
      steps.removeFirst(12)
      earlier += 12
    }
    steps.append(effect)
  }

  mutating func button(_ payload: Payload, role: String?) {
    guard let proof = payload["pressed"] as? Payload,
      let approved = proof["approved"] as? Bool, let change = proof["effect"] as? String
    else {
      exclude()
      return
    }
    if approved { reviewed = true }
    switch change {
    case "revealed": record(role == "menu" ? .revealMenu : .expandOptions)
    case "selected": record(role == "tab" ? .chooseTab : .chooseControl)
    case "dialog": record(.openClearDialog)
    case "cleared": record(.clearDrawing)
    case "removed": record(.removeSelection)
    default: exclude()
    }
  }

  mutating func input(_ offer: ActionOffer) {
    if offer.effect == .appended || offer.op == "append" {
      exclude()
      return
    }
    if offer.op == "shortcut" { record(.shortcut) }
    switch offer.effect {
    case .pointer: record(.movePointer)
    case .focus: record(.focusField)
    case .selection: record(.select)
    case .menu: record(.revealMenu)
    case .expanded: record(.expandOptions)
    case .collapsed: record(.collapse)
    case .checked: record(.check)
    case .unchecked: record(.uncheck)
    case .value: record(.adjustValue)
    case .minimized: record(.minimize)
    case .restored: record(.restore)
    case .windowed: record(.leaveFullScreen)
    case .fullScreen: record(.enterFullScreen)
    case .appended: exclude()
    }
  }

  // The key exists in memory only until SQLite salts and hashes it. Keep order
  // and negation. A different task or application cannot borrow this method.
  static func matchKey(_ text: String, foreground: String?) -> String? {
    guard MemoryFact.eligibleQuery(text, recent: []), let foreground,
      MemoryFact.label(foreground), text.utf16.count <= 160
    else { return nil }
    let key = MemoryFact.key(text)
      .replacing(/^(?:(?:please|hey saga|saga|can you|could you|would you) )+/, with: "")
      .replacing(/[ ]please$/, with: "")
    guard (2...24).contains(key.split(separator: " ").count) else { return nil }
    return MemoryFact.key(foreground) + "\n" + key
  }

  static func eligible(_ text: String, recent: [[String: String]]) -> Bool {
    guard MemoryFact.safeText(text), !MemoryFact.wantsWrite(text),
      !BrowsingMode.isPrivate(text, recent: recent),
      !recent.contains(where: { BrowsingMode.isPrivate($0["request"] ?? "", recent: []) })
    else { return false }
    return true
  }
}
