import AppKit
import WebKit

// The peer never loads a remote document. A non-persistent, isolated page
// provides Apple's WebRTC echo cancellation, H.264 and speaker playback.
@MainActor
final class LivePeer: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
  static let origin = URL(string: "https://saga.invalid/")!
  private var page: WKWebView?
  private var loaded = false
  var onLoad: (() -> Void)?
  var onEvent: ((Payload) -> Void)?
  var onFailure: (() -> Void)?

  func load(
    in host: NSView, script: URL? = Bundle.main.url(forResource: "LivePeer", withExtension: "js")
  ) throws {
    guard page == nil, let script else { throw Stop.bridge }
    let code = try String(contentsOf: script, encoding: .utf8)
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.mediaTypesRequiringUserActionForPlayback = []
    config.userContentController.addUserScript(
      WKUserScript(source: code, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    config.userContentController.add(self, name: "sagaLive")
    let view = WKWebView(frame: CGRect(x: 24, y: 12, width: 2, height: 2), configuration: config)
    page = view
    view.uiDelegate = self
    view.navigationDelegate = self
    host.addSubview(view, positioned: .below, relativeTo: nil)
    view.loadHTMLString(
      """
      <!doctype html><meta http-equiv="Content-Security-Policy"
      content="default-src 'none'; img-src data:; media-src blob:; base-uri 'none'; form-action 'none'"><body></body>
      """, baseURL: Self.origin)
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
    decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
  ) {
    decisionHandler(
      webView === page && !loaded && action.targetFrame?.isMainFrame == true
        && action.request.url == Self.origin ? .allow : .cancel)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard webView === page, !loaded else { return }
    loaded = true
    onLoad?()
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onFailure?() }

  func webView(
    _ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
    initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
    decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
  ) {
    decisionHandler(
      webView === page && loaded && frame.isMainFrame && type == .microphone
        && origin.protocol == "https" && origin.host == Self.origin.host ? .grant : .deny)
  }

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    guard let page, message.webView === page, message.frameInfo.isMainFrame, loaded,
      let body = message.body as? Payload
    else { return }
    guard body["type"] as? String == "event", let event = body["value"] as? Payload
    else {
      onFailure?()
      return
    }
    onEvent?(event)
  }

  func run(_ code: String, _ arguments: Payload) async throws -> Any? {
    guard let page, loaded else { throw Stop.cancelled }
    try Task.checkCancellation()
    return try await page.callAsyncJavaScript(
      code, arguments: arguments, in: nil, contentWorld: .page)
  }

  func close() {
    guard let view = page else { return }
    page = nil
    onLoad = nil
    onEvent = nil
    onFailure = nil
    view.configuration.userContentController.removeScriptMessageHandler(forName: "sagaLive")
    view.stopLoading()
    view.setMicrophoneCaptureState(.none, completionHandler: nil)
    view.evaluateJavaScript("window.sagaPeer?.close()")
    view.removeFromSuperview()
    // Retain the peer just long enough for the final usage acknowledgement.
    Task { @MainActor in
      try? await Task.sleep(for: .seconds(2))
      view.uiDelegate = nil
      view.navigationDelegate = nil
    }
  }
}
