import Carbon.HIToolbox
import SwiftUI

struct PermissionFile: NSViewRepresentable {
  let setup: Setup
  let name: String
  func makeNSView(context: Context) -> SagaDropTile {
    let row = SagaDropTile()
    row.setup = setup
    row.setAccessibilityElement(true)
    row.setAccessibilityRole(.button)
    return row
  }
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: SagaDropTile, context: Context) -> CGSize?
  {
    CGSize(width: proposal.width ?? 500, height: 44)
  }
  func updateNSView(_ row: SagaDropTile, context: Context) {
    row.title = name
    row.setAccessibilityLabel(translated("Drag \(name) into System Settings"))
    row.toolTip = translated("Drag the app into the list, or click to reopen System Settings.")
    row.window?.invalidateCursorRects(for: row)
  }
}

struct ShortcutSettings: View {
  @ObservedObject var setup: Setup
  @AppStorage("sagaShortcuts") private var raw = "{}"
  @AppStorage(TalkKey.setting) private var talk = TalkKey.command.rawValue
  @AppStorage("disableSagaVoice") private var mute = false
  @State private var warning = ""
  private let titles = [
    translated("Wake me up"), translated("Show or hide me"), translated("Start or stop listening"),
    translated("Stop what I’m doing"), translated("Put me back in the middle"),
  ]
  private var current: [String: String] {
    (try? JSONDecoder().decode([String: String].self, from: Data(raw.utf8))) ?? [:]
  }
  private var resolved: [String: String] {
    SagaShortcuts.resolvedShortcuts(from: raw)
  }

  private func change(_ action: String, _ key: String?) {
    var values = current
    if let key {
      guard let chord = SagaChord(key) else {
        warning = translated("Use a letter, a number or Space, together with Command, Option or Control.")
        return
      }
      guard !MacShortcuts.uses(chord) else {
        warning = translated("Your Mac already uses \(SagaChord.display(key)) itself. Pick another one.")
        return
      }
      guard !resolved.contains(where: { $0.key != action && $0.value == key }) else {
        warning = translated("You already use that one for something else here.")
        return
      }
    }
    warning = ""
    if let key {
      values[action] = key
    } else if action == "activate" {
      values["activate"] = ""
    } else {
      values[action] = nil
    }
    if let data = try? JSONEncoder().encode(values) {
      raw = String(decoding: data, as: UTF8.self)
      setup.updateControls()
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      BigTitle(text: translated("Shortcuts"))
      Said(translated("They work in every app while I’m running."), size: 14)
        .foregroundStyle(NotebookColor.quiet).padding(.bottom, 10)
      TalkKeyCard(key: TalkKey.chosen(talk), down: setup.talkKeyDown, off: mute) { key in
        talk = key.rawValue
        setup.updateControls()
      }
      .padding(.bottom, 14)
      ForEach(Array(SagaShortcuts.actions.enumerated()), id: \.element) { index, action in
        SettingRow(
          title: titles[index],
          detail: setup.conflicts.contains(action)
            ? translated("Your Mac or another app already uses this one. Pick different keys.") : ""
        ) {
          HStack(spacing: 8) {
            ChordView(value: resolved[action], title: titles[index]) { change(action, $0) }
              .frame(width: 150, height: 32)
            Button {
              change(action, nil)
            } label: {
              Image(systemName: "xmark")
            }
            .buttonStyle(DotStyle()).disabled(resolved[action] == nil).help("Clear")
            .accessibilityLabel(translated("Clear \(titles[index])"))
          }
        }
      }
      if !warning.isEmpty {
        HStack(spacing: 9) {
          Sketch(kind: .loop, size: 18)
          Said(warning, size: 14)
        }.padding(.top, 10)
      }
    }
  }
}

struct ChordView: NSViewRepresentable {
  var value: String?
  let title: String
  let change: (String) -> Void
  func makeNSView(context: Context) -> ChordButton {
    let button = ChordButton()
    button.target = button
    button.action = #selector(ChordButton.begin)
    button.bezelStyle = .rounded
    return button
  }
  func updateNSView(_ button: ChordButton, context: Context) {
    button.setAccessibilityLabel(title)
    button.value = value
    button.change = change
    button.render()
  }
}

/// The key to talk, drawn as a key. It goes down together with the real one.
struct TalkKeyCard: View {
  let key: TalkKey
  let down: Bool
  let off: Bool
  let choose: (TalkKey) -> Void
  @Still private var still

  private var taken: Bool {
    let known = UserDefaults.standard.stringArray(forKey: TalkKey.takenSetting) ?? []
    let mine: [TalkKey] = key == .command ? [.leftCommand, .rightCommand] : [key]
    return mine.contains { known.contains($0.rawValue) }
  }
  private var title: String {
    if off { return translated("Talking to me is off") }
    if key == .off { return translated("No key to talk") }
    if down { return translated("That’s it. Now talk.") }
    switch key {
    case .leftCommand: return translated("Hold left ⌘ to talk")
    case .rightCommand: return translated("Hold right ⌘ to talk")
    default: return translated("Hold \(key.symbol) to talk")
    }
  }
  private var detail: String {
    if off { return translated("Switch it on under Talk and see.") }
    if key == .off { return translated("Pick one, and you can talk to me from any app.") }
    if taken { return translated("Another app listens to this key too. Pick a different one.") }
    return translated("Let go and I start. Tap it twice and I keep listening. Twice again and I stop.")
  }

  var body: some View {
    HStack(spacing: 20) {
      cap
      VStack(alignment: .leading, spacing: 5) {
        Text(title).font(.system(size: 20, weight: .heavy))
        Said(detail, size: 14).foregroundStyle(NotebookColor.quiet)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
      Menu {
        ForEach(TalkKey.allCases, id: \.self) { other in
          Button {
            choose(other)
          } label: {
            if other == key { Label(other.name, systemImage: "checkmark") } else { Text(other.name) }
          }
        }
      } label: {
        Text("Change").font(.system(size: 12.5, weight: .bold))
      }
      .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      .padding(.horizontal, 12).padding(.vertical, 6)
      .background(NotebookColor.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .accessibilityLabel("Change the key to talk")
    }
    .padding(18)
    .background(NotebookColor.ice, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
  }

  private var cap: some View {
    let works = !off && key != .off
    let pushed = down && works
    return VStack(spacing: 1) {
      Text(works ? key.symbol : "–").font(.system(size: 30, weight: .medium))
      if key == .leftCommand || key == .rightCommand {
        Text(key == .leftCommand ? "left" : "right").font(.system(size: 11, weight: .bold))
      }
    }
    .foregroundStyle(pushed ? .white : NotebookColor.ink)
    .frame(width: 72, height: 66)
    .background(
      pushed ? NotebookColor.blue : NotebookColor.sheet,
      in: RoundedRectangle(cornerRadius: 15, style: .continuous)
    )
    .offset(y: pushed ? 5 : 0)
    .background(
      RoundedRectangle(cornerRadius: 15, style: .continuous)
        .fill(pushed ? NotebookColor.ink : NotebookColor.edge).offset(y: 6)
    )
    .padding(.bottom, 6)
    .opacity(works ? 1 : 0.5)
    .animation(still ? nil : .spring(duration: 0.18), value: pushed)
    .accessibilityHidden(true)
  }
}

final class ChordButton: NSButton {
  var value: String?
  var change: ((String) -> Void)?
  var recording = false
  override var acceptsFirstResponder: Bool { true }
  @objc func begin() {
    guard window?.makeFirstResponder(self) == true else { return }
    recording = true
    render()
  }
  func render() {
    title =
      recording
      ? translated("Press the keys…") : value.map(SagaChord.display) ?? translated("Choose keys")
  }
  override func resignFirstResponder() -> Bool {
    recording = false
    render()
    return super.resignFirstResponder()
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if recording && window?.firstResponder === self {
      keyDown(with: event)
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
  override func keyDown(with event: NSEvent) {
    guard recording else {
      super.keyDown(with: event)
      return
    }
    recording = false
    render()
    if event.keyCode == 53 { return }
    guard let value = SagaChord.from(event) else {
      NSSound.beep()
      return
    }
    change?(value)
  }
}

extension SagaChord {
  static func from(_ event: NSEvent) -> String? {
    guard !event.modifierFlags.contains(.function), !event.isARepeat else { return nil }
    var parts = [String]()
    for (flag, label): (NSEvent.ModifierFlags, String) in [
      (.control, "Control"), (.option, "Option"), (.shift, "Shift"), (.command, "Command"),
    ] where event.modifierFlags.contains(flag) { parts.append(label) }
    if event.keyCode == UInt16(kVK_Space) {
      return (parts + ["Space"]).joined(separator: "+")
    }
    guard
      let key = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".first(where: {
        SagaChord("Control+" + String($0))?.key == UInt32(event.keyCode)
      })
    else { return nil }
    return (parts + [String(key)]).joined(separator: "+")
  }
}
