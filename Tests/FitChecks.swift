import AppKit

// Places with a fixed size, and every language Saga is shown in. A word that is cut off, or a
// button that hides half of its name, is found here and not by the person who reads it.
@MainActor extension NativeChecks {
  static func fitChecks() throws {
    var wrong = [String]()
    for language in ["en", "da", "es", "fi", "fr", "hi", "sv"] {
      let file = "Resources/\(language).lproj/Localizable.strings"
      guard let table = NSDictionary(contentsOfFile: file) as? [String: String] else { throw Stop.screen }
      func text(_ key: String, _ parts: CVarArg...) -> String {
        guard let text = table[key] else { preconditionFailure("\(language) misses: \(key)") }
        return parts.isEmpty ? text : String(format: text, arguments: parts)
      }
      func fit(_ text: String, _ width: CGFloat, _ font: NSFont, lines: CGFloat = 1, _ place: String) {
        let box = (text as NSString).boundingRect(
          with: CGSize(width: lines == 1 ? .greatestFiniteMagnitude : width, height: .greatestFiniteMagnitude),
          options: .usesLineFragmentOrigin, attributes: [.font: font])
        // Hindi letters stand taller than Latin ones, so a line is measured with its own letters.
        let line = (String(text.prefix(4)) as NSString).size(withAttributes: [.font: font]).height
        if box.width > width || box.height > line * lines + 2 {
          wrong.append("\(language), \(place): \(Int(box.width)) of \(Int(width)), \(Int(box.height)) high: \(text)")
        }
      }
      func button(_ title: String, _ width: CGFloat, _ place: String) {
        let button = NSButton(title: title, target: nil, action: nil)
        button.bezelStyle = .rounded
        if button.intrinsicContentSize.width > width {
          wrong.append("\(language), \(place): \(Int(button.intrinsicContentSize.width)) of \(Int(width)): \(title)")
        }
      }
      let bar = NSFont.systemFont(ofSize: 13, weight: .medium)

      // The one line to type in, beside the face and in front of the microphone.
      for key in ["Type yes or no…", "Reply yes or no…", "Type while muted", "Talk or type", "Ask Saga…"] {
        fit(text(key), 164, bar, "to type in")
      }
      for sign in ["⌘", "⌥", text("left ⌘"), text("right ⌘")] {
        fit(text("Type, or hold %@ to talk", sign), 178, bar, "to type in")
      }

      // Two lines beside the face, with the stop button.
      for file in ["App", "TalkKey", "NativeSession"] {
        let code = try String(contentsOfFile: "Sources/Saga/\(file).swift", encoding: .utf8)
        for line in code.split(separator: "\n") where line.contains("caption.stringValue = ") {
          for found in line.matches(of: /"([^"\\]*\p{L}[^"\\]*)"/) where table[String(found.1)] != nil {
            fit(text(String(found.1)), 206, bar, lines: 2, "in the bar")
          }
        }
      }

      // The small menu under the three dots.
      for key in ["Share screen", "Listen to this app", "Voice replies", "Hide from screen share", "Active overlays"] {
        let toggle = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        let room = 228 - toggle.intrinsicContentSize.width
        fit(text(key), room, .systemFont(ofSize: 12.5, weight: .medium), "in the menu")
      }
      for key in ["Dock to Notch", "Saga Settings…"] {
        fit(text(key), 224, .systemFont(ofSize: 12, weight: .medium), "in the menu")
      }

      // The window that starts a talk.
      for key in [
        "Start listening + share screen", "Start listening (controls only)", "Start voice + share front window",
        "Start voice only", "Cancel",
      ] { fit(text(key), 276, .systemFont(ofSize: 12.5, weight: .semibold), "the start window") }
      fit(
        text("Reply in text only (no voice back)"), 266, .systemFont(ofSize: 12, weight: .medium),
        "the start window")

      // The card that asks before Saga does something.
      let app = "Google Chrome", site = "nationalgeographic.com"
      let title = NSFont.systemFont(ofSize: 11, weight: .semibold)
      for key in ["Front window", "Private window", "Check website"] {
        fit("SAGA   /   " + text(key), 356, title, "the card’s title")
      }
      fit("SAGA   /   " + app, 356, title, "the card’s title")
      let question = NSFont.systemFont(ofSize: 16, weight: .semibold)
      for said in [
        text("The editor warns of lasting or shared changes. Clear this drawing?"),
        text("Clear the entire drawing in this window?"), text("Remove the selected object from this drawing?"),
        text("Perform “%@” in this window?", "Delete message"), text("Press “%@” in this window?", "Delete message"),
        text("Open “%@” in a private window?", site), text("Did you mean “%@”?", site),
      ] { fit(said, 356, question, lines: 2, "the card’s question") }
      let hint = NSFont.systemFont(ofSize: 13, weight: .medium)
      for phrase in table.keys where phrase.hasPrefix("Yes, ") {
        fit(text("Say “%@” or click below.", text(phrase)), 356, hint, "the card’s hint")
      }
      fit(text("Hold %@ to answer, or choose below.", text("left ⌘")), 356, hint, "the card’s hint")
      fit(text("The microphone is off. Choose an option below."), 356, hint, "the card’s hint")
      fit(text("This request expires in 30 seconds."), 356, hint, "the card’s hint")
      button(text("Cancel"), 92, "the card’s button")
      for key in ["Clear drawing", "Remove object", "Press button", "Open privately", "Open website"] {
        button(text(key), 150, "the card’s button")
      }

      // The guide that floats over System Settings.
      for key in [
        "Drag %@ to the list in System Settings to allow device control. Turn on its switch if it’s already listed.",
        "Drag %@ to the Screen Recording list in System Settings. Turn on its switch if it’s already listed.",
      ] {
        fit(text(key, "Saga.app"), 414, .systemFont(ofSize: 12.6, weight: .medium), lines: 2, "the guide")
      }
      for key in [
        "Saga can use this Mac and see your screen. You can turn seeing off in Settings.",
        "Saga can use this Mac. Seeing your screen is off in Settings.",
      ] {
        fit(text(key), 450, .systemFont(ofSize: 12.6, weight: .medium), lines: 2, "the guide")
      }
      fit(
        text(
          "When you ask me something, I look at your screen, and whoever thinks for me gets the picture. You can turn that off in Settings."
        ), 450, .systemFont(ofSize: 12 * 0.85), lines: 2, "the guide")

      // The buttons that switch the language.
      for key in ["Switch", "Cancel"] {
        fit(text(key), 330, .systemFont(ofSize: 15, weight: .heavy), "the language card")
      }

      // A leaf of the calendar.
      for key in ["Lately", "Today", "Yesterday"] {
        fit(text(key), 66, .systemFont(ofSize: 10.5 * 0.85, weight: .bold), "the calendar")
      }
    }
    guard wrong.isEmpty else { fatalError("Too long:\n" + wrong.joined(separator: "\n")) }
    print("Every language fits where the room is fixed.")
  }
}
