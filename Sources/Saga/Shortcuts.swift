import AppKit
import Carbon.HIToolbox

// Register only the chords the user chose. No keyboard event tap.
struct SagaChord {
  let key: UInt32
  let modifiers: UInt32
  init?(_ text: String) {
    let parts = text.components(separatedBy: "+")
    // Virtual hardware positions match KeyboardEvent.code.
    let keys: [Character: Int] = [
      "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D, "E": kVK_ANSI_E,
      "F": kVK_ANSI_F, "G": kVK_ANSI_G, "H": kVK_ANSI_H, "I": kVK_ANSI_I, "J": kVK_ANSI_J,
      "K": kVK_ANSI_K, "L": kVK_ANSI_L, "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O,
      "P": kVK_ANSI_P, "Q": kVK_ANSI_Q, "R": kVK_ANSI_R, "S": kVK_ANSI_S, "T": kVK_ANSI_T,
      "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X, "Y": kVK_ANSI_Y,
      "Z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
      "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8,
      "9": kVK_ANSI_9,
    ]
    guard let last = parts.last else { return nil }
    let index: Int
    let letter: Character?
    if last == "Space" {
      index = kVK_Space
      letter = nil
    } else if last.count == 1, let ch = last.first, ch.isASCII, ch.isLetter || ch.isNumber,
      let mapped = keys[ch]
    {
      index = mapped
      letter = ch
    } else {
      return nil
    }
    var mask: UInt32 = 0
    for part in parts.dropLast() {
      let bit: UInt32
      switch part {
      case "Command": bit = UInt32(cmdKey)
      case "Control": bit = UInt32(controlKey)
      case "Option": bit = UInt32(optionKey)
      case "Shift": bit = UInt32(shiftKey)
      default: return nil
      }
      guard mask & bit == 0 else { return nil }
      mask |= bit
    }
    guard mask & UInt32(cmdKey | controlKey | optionKey) != 0 else { return nil }
    if let letter {
      guard !(mask == UInt32(cmdKey) && "QWACVXZHMN".contains(letter)) else { return nil }
    } else {
      // Keep Command+Space reserved for Spotlight while allowing Option+Space,
      // Control+Space, Command+Shift+Space, etc.
      guard mask != UInt32(cmdKey) else { return nil }
    }
    key = UInt32(index)
    modifiers = mask
  }

  static func display(_ text: String) -> String {
    text
      .replacingOccurrences(of: "Command+", with: "⌘")
      .replacingOccurrences(of: "Control+", with: "⌃")
      .replacingOccurrences(of: "Option+", with: "⌥")
      .replacingOccurrences(of: "Shift+", with: "⇧")
      // Only for the eye. What is kept says "Space" in every language.
      .replacingOccurrences(of: "Space", with: translated("Space"))
  }
}

private let signature: OSType = 0x5341_4741
@MainActor final class SagaShortcuts {
  private var handler: EventHandlerRef?
  private var registrations: [EventHotKeyRef] = []
  private var saved: String?
  private(set) var conflicts = [String]()
  weak var owner: Writer?
  static let actions = ["activate", "toggle", "voice", "stop", "center"]
  static let defaultActivateShortcut = "Command+Shift+K"

  static func resolvedShortcuts(from raw: String) -> [String: String] {
    let map = (try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8))) ?? [:]
    var result = [String: String]()
    for action in actions {
      if let value = map[action], !value.isEmpty {
        result[action] = value
      }
    }
    if map["activate"] == nil && !result.values.contains(defaultActivateShortcut) {
      result["activate"] = defaultActivateShortcut
    }
    return result
  }

  func activeShortcutDisplay(for action: String) -> String? {
    let raw = UserDefaults.standard.string(forKey: "sagaShortcuts") ?? "{}"
    return Self.resolvedShortcuts(from: raw)[action].map(SagaChord.display)
  }

  func bind(_ writer: Writer) {
    owner = writer
    var type = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        guard let event, let context else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        guard
          GetEventParameter(
            event, EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            == noErr,
          id.signature == signature
        else { return OSStatus(eventNotHandledErr) }
        let shortcuts = Unmanaged<SagaShortcuts>.fromOpaque(context).takeUnretainedValue()
        let index = Int(id.id)
        MainActor.assumeIsolated { shortcuts.perform(index) }
        return noErr
      }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    reload()
  }
  func reload() {
    let raw = UserDefaults.standard.string(forKey: "sagaShortcuts") ?? "{}"
    guard raw != saved else { return }
    saved = raw
    for key in registrations { UnregisterEventHotKey(key) }
    registrations.removeAll()
    conflicts.removeAll()
    let resolved = Self.resolvedShortcuts(from: raw)
    for (index, action) in Self.actions.enumerated() {
      guard let text = resolved[action], !text.isEmpty else { continue }
      var ref: EventHotKeyRef?
      let id = EventHotKeyID(signature: signature, id: UInt32(index))
      guard handler != nil, let chord = SagaChord(text), !MacShortcuts.uses(chord),
        RegisterEventHotKey(chord.key, chord.modifiers, id, GetApplicationEventTarget(), 0, &ref)
          == noErr,
        let ref
      else {
        conflicts.append(action)
        continue
      }
      registrations.append(ref)
    }
  }
  func perform(_ index: Int) {
    guard Self.actions.indices.contains(index) else { return }
    perform(action: Self.actions[index])
  }
  func perform(action: String) {
    guard let owner else { return }
    switch action {
    case "activate":
      if !owner.win.isVisible || owner.isNotchTucked {
        owner.expandNotchForInput()
      } else if owner.dockedToHardwareNotch && owner.morePopover == nil
        && owner.liveLauncher == nil && owner.run == nil
        && owner.lastOperator?.review?.isConversational != true
        && owner.command.stringValue.isEmpty
        && (owner.typing || owner.forceNotchExpanded)
      {
        owner.tuckNotch()
      } else if !owner.dockedToHardwareNotch && owner.win.isKeyWindow
        && owner.command.currentEditor() != nil && owner.command.stringValue.isEmpty
        && owner.morePopover == nil && owner.liveLauncher == nil
      {
        owner.handBackKeyboard()
      } else {
        owner.expandNotchForInput()
      }
    case "toggle":
      if owner.win.isVisible {
        if owner.isNotchTucked {
          owner.expandNotchForInput()
        } else {
          owner.endVoiceLog("hidden")
          owner.stopSession()
          owner.win.orderOut(nil)
        }
      } else {
        owner.win.orderFrontRegardless()
        owner.scheduleFollow()
      }
    case "voice":
      owner.toggleListening()
    case "stop": owner.stopSession()
    case "center":
      owner.barPosition.anchor = CGPoint(x: 0.5, y: 0.5)
      owner.barPosition.leftNotch = true
      owner.keepPlace(on: owner.barScreen)
      if let geo = owner.testGeometryOverride {
        owner.showBar(geometry: geo, forcePosition: true)
      } else if let screen = owner.barScreen ?? NSScreen.main {
        owner.placeBar(on: screen)
      } else {
        owner.showBar()
      }
      owner.win.orderFrontRegardless()
      owner.scheduleFollow()
    default: break
    }
  }
  func close() {
    for key in registrations { UnregisterEventHotKey(key) }
    if let handler { RemoveEventHandler(handler) }
  }
}
