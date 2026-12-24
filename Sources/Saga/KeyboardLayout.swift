import AppKit
import Carbon

// Virtual ANSI key positions are not characters. Resolve the shortcut in
// the active input layout, including command-specific mappings. If macOS
// cannot supply an unambiguous mapping, do not synthesize a keystroke.
enum KeyboardLayout {
  static func unique(
    _ letter: String, candidates: [CGKeyCode],
    read: (CGKeyCode, Bool) -> String?
  ) -> CGKeyCode? {
    guard letter.wholeMatch(of: /[A-Z0-9]/) != nil else { return nil }
    let lower = letter.lowercased()
    func matches(_ value: String?) -> Bool {
      guard let value, value.utf8.count == 1 else { return false }
      return value == letter || value == lower
    }
    let keys = candidates.filter { key in
      matches(read(key, false)) && matches(read(key, true))
    }
    return keys.count == 1 ? keys.first : nil
  }

  @MainActor static func resolve(_ letter: String) -> CGKeyCode? {
    guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
      let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
    else { return nil }
    let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
    guard CFDataGetLength(data) >= MemoryLayout<UCKeyboardLayout>.size,
      let bytes = CFDataGetBytePtr(data)
    else { return nil }
    let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
    let hardware = UInt32(LMGetKbdType())
    return withExtendedLifetime(source) {
      unique(letter, candidates: (0...50).map(CGKeyCode.init)) { key, useCommand in
        var state: UInt32 = 0
        var size = 0
        var buffer = [UniChar](repeating: 0, count: 8)
        let flags = useCommand ? UInt32(cmdKey) >> 8 : 0
        let status = UCKeyTranslate(
          layout, key, UInt16(kUCKeyActionDown), flags, hardware,
          OptionBits(kUCKeyTranslateNoDeadKeysMask), &state, buffer.count, &size, &buffer)
        guard status == noErr, size == 1, state == 0 else { return nil }
        return String(utf16CodeUnits: buffer, count: size)
      }
    }
  }
}
