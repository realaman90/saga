import AppKit
import SwiftUI

enum AccessStep: Equatable {
  case control, recording, done
  init(_ grants: MacAccess) {
    self = !grants.control ? .control : grants.screen ? .done : .recording
  }
  var pane: String? {
    switch self {
    case .control: return "Privacy_Accessibility"
    case .recording: return "Privacy_ScreenCapture"
    default: return nil
    }
  }
  /// Said before macOS asks, because it is on from the start.
  static var seeing: String {
    translated(
      "When you ask me something, I look at your screen, and whoever thinks for me gets the picture. You can turn that off in Settings."
    )
  }
  func instruction(_ file: String, sees: Bool) -> String {
    switch self {
    case .control:
      return translated(
        "Drag \(file) to the list in System Settings to allow device control. Turn on its switch if it’s already listed."
      )
    case .recording:
      return translated(
        "Drag \(file) to the Screen Recording list in System Settings. Turn on its switch if it’s already listed."
      )
    case .done:
      return sees
        ? translated("Saga can use this Mac and see your screen. You can turn seeing off in Settings.")
        : translated("Saga can use this Mac. Seeing your screen is off in Settings.")
    }
  }

}

// AppKit points. Sit just over the titlebar, or as high as the visible
// work area permits. Never move the user's Settings window.
struct AccessPanelFrame {
  static let size = CGSize(width: 620, height: 128)
  /// Room for the sentence about what Saga does with the screen.
  static let talking = CGSize(width: 620, height: 168)
  static func size(for step: AccessStep, sees: Bool) -> CGSize {
    step == .recording && sees ? talking : size
  }
  static func origin(in area: CGRect, settings: CGRect? = nil, size: CGSize = size) -> CGPoint {
    let center = settings?.midX ?? area.midX
    let x = min(area.maxX - size.width - 8, max(area.minX + 8, center - size.width / 2))
    let proposed = (settings?.maxY ?? area.maxY) - 28
    let y = min(area.maxY - size.height - 8, max(area.minY + 8, proposed))
    return CGPoint(x: max(area.minX, x.rounded()), y: max(area.minY, y.rounded()))
  }
  @MainActor static func settingsWindow() -> CGRect? {
    guard
      let pid = NSRunningApplication.runningApplications(
        withBundleIdentifier: "com.apple.systempreferences"
      ).first?.processIdentifier,
      let list = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return nil }
    // Only the window owner's process ID, normal window layer and geometry
    // are used. This works before either permission has been granted.
    for row in list {
      guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
        row[kCGWindowLayer as String] as? Int == 0,
        let data = row[kCGWindowBounds as String] as? [String: Any],
        let rect = CGRect(dictionaryRepresentation: data as CFDictionary),
        rect.width >= 420, rect.height >= 300
      else { continue }
      return flip(rect)
    }
    return nil
  }
}

struct PermissionPanel: View {
  @ObservedObject var setup: Setup
  var presented: AccessStep? = nil
  var preview: AccessStep? = nil
  private var step: AccessStep { preview ?? presented ?? setup.accessStep }
  /// Whether Saga may look at the screen, as it was when this step came up.
  var sees: Bool
  private var size: CGSize { AccessPanelFrame.size(for: step, sees: sees) }
  private var file: String {
    preview == nil ? setup.permissionBundle.lastPathComponent : "Saga.app"
  }
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 12) {
        Image(systemName: step == .done ? "checkmark.circle.fill" : "hand.draw")
          .font(.system(size: 22, weight: .medium))
          .foregroundStyle(step == .done ? Color.green : .accentColor)
          .frame(width: 28)
          .accessibilityHidden(true)
        Text(step.instruction(file, sees: sees)).font(.system(size: 14, weight: .medium))
          .multilineTextAlignment(.leading).lineLimit(2).minimumScaleFactor(0.90)
          .frame(maxWidth: .infinity, alignment: .leading)
        if step.pane != nil {
          Menu {
            Button("Open System Settings") { setup.openCurrentPane() }
            Button("Show in Finder") { setup.reveal() }
            Button("Ask macOS directly") { setup.requestNativePrompt() }
          } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 16))
          }
          .menuStyle(.borderlessButton).menuIndicator(.hidden)
          .frame(width: 25, height: 24).accessibilityLabel("More options")
        }
        Button {
          setup.dismissGuide()
        } label: {
          Image(systemName: "xmark.circle.fill").font(.system(size: 16))
            .foregroundStyle(.secondary).frame(width: 22, height: 22)
        }.buttonStyle(.plain).help("Close guide").accessibilityLabel("Close guide")
      }.padding(.leading, 47).padding(.trailing, 8).frame(height: 38)
      if step == .recording, sees {
        Text(AccessStep.seeing).font(.system(size: 12)).foregroundStyle(.secondary)
          .multilineTextAlignment(.leading).lineLimit(2).minimumScaleFactor(0.85)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.leading, 87).padding(.trailing, 47).frame(height: 30)
      }
      HStack(spacing: 14) {
        Button {
          setup.finishGuide()
        } label: {
          Image(systemName: "chevron.left").font(.system(size: 12, weight: .bold))
            .frame(width: 22, height: 22)
            .background(.primary.opacity(0.16), in: Circle())
        }.buttonStyle(.plain).accessibilityLabel("Back to Saga settings")
          .help("Back to Saga settings")
        if step.pane != nil {
          PermissionFile(setup: setup, name: file).frame(maxWidth: .infinity).frame(height: 44)
        } else {
          Spacer()
          if step == .done { Text("Access ready").foregroundStyle(.secondary) }
        }
      }.frame(height: 44)
    }
    .padding(.horizontal, 20)
    .frame(width: size.width, height: size.height)
    .modifier(GlassPanelStyle())
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(
        Color.accentColor.opacity(0.35), lineWidth: 1)
    )
    .animation(reduced ? nil : .easeInOut(duration: 0.18), value: step)
    .accessibilityElement(children: .contain)
  }
}

private struct GlassPanelStyle: ViewModifier {
  func body(content: Content) -> some View {
    if #available(macOS 26.0, *) {
      content.background {
        RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.clear)
          .glassEffect(.regular, in: .rect(cornerRadius: 20))
      }
    } else {
      content.background(
        .regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
  }
}
