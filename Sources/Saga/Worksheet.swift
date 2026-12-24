import AppKit

extension Operator {
  // A fresh private directory for each request. The model never chooses a
  // path, formula string, shell command, or existing document to overwrite.
  func worksheet(_ json: String) async throws -> NSRunningApplication {
    try tick("buildingSheet")
    let fm = FileManager.default
    guard json.utf8.count <= 12000 else { throw Stop.unsupported }
    let data = try Policy.workbook(json)
    let id = UUID().uuidString
    try Task.checkCancellation()
    let destination = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Saga/Workbooks", isDirectory: true)
    try fm.createDirectory(
      at: destination, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let stem = "Saga " + String(id.prefix(8))
    let url = destination.appendingPathComponent(stem + ".xlsx")
    try data.write(to: url, options: .withoutOverwriting)
    taskTrace?.record(.makeWorkbook)
    steps += 1
    try tick("openingSheet")
    let choices = [
      ("/Applications/Microsoft Excel.app", "com.microsoft.Excel"),
      ("/Applications/Numbers.app", "com.apple.iWork.Numbers"),
    ]
    guard let pair = choices.first(where: { Bundle(path: $0.0)?.bundleIdentifier == $0.1 }) else {
      throw Stop.noTarget
    }
    let app = try await NSWorkspace.shared.open(
      [url], withApplicationAt: URL(fileURLWithPath: pair.0),
      configuration: NSWorkspace.OpenConfiguration())
    guard app.bundleIdentifier == pair.1, app.bundleURL?.resolvingSymlinksInPath().path == pair.0
    else { throw Stop.focus }
    for _ in 0..<80 {
      try await Task.sleep(nanoseconds: 125_000_000)
      if let view = try? Viewport.read(app),
        let title = axValueOf(view.window, kAXTitleAttribute) as? String, title.contains(stem)
      {
        if !app.isActive { app.activate() }
        try await Task.sleep(nanoseconds: 500_000_000)
        try Task.checkCancellation()
        steps += 1
        return app
      }
    }
    throw Stop.sheetOpen
  }
}
