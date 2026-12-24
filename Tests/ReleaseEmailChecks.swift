import Foundation

private final class RejectedSignup: Transport {
  let reason: Stop
  init(_ reason: Stop) { self.reason = reason }
  func send(_ request: URLRequest, hasImage: Bool) async throws -> Payload {
    precondition(!hasImage)
    throw reason
  }
  func cancel() {}
}

extension NativeChecks {
  @MainActor static func releaseEmailChecks() async throws {
    let defaults = UserDefaults.forTest()
    let settings = Preferences.forTest(defaults: defaults, vault: TestVault())
    let form = ReleaseSignup()
    let transport = FixtureTransport()
    precondition(!settings.releaseOfferSeen && !ReleaseSignup.enabled && transport.calls.isEmpty)
    settings.markReleaseOfferSeen()
    precondition(Preferences.forTest(defaults: defaults, vault: TestVault()).releaseOfferSeen)
    for bad in [
      "", "not-an-email", "bad@local", "foo..bar@example.com", "x@-test.invalid", "xx@a.com\n",
      "x@example.com\r\nCc:owner@example.com", "two@x.org,one@x.org", "person@x.example/path",
      "x@a@b.org", " @a.org", "a@localhost", ".x@x.org", "a@b.c", "☃@example.com",
      String(repeating: "a", count: 65) + "@example.com",
    ] {
      form.email = bad
      await form.join(using: transport)
      precondition(form.phase == .invalid && transport.calls.isEmpty)
    }

    form.email = " Ada+Saga@example.org "
    precondition(form.phase == .form)
    transport.replies = [["status": "check_email"]]
    await form.join(using: transport)
    await form.join(using: transport)
    precondition(transport.calls.count == 1 && form.phase == .checkInbox)
    let request = transport.calls[0]
    let body = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: String]
    precondition(body == ["email": "Ada+Saga@example.org", "consent": "saga-release-emails-v1"])
    precondition(request.url?.absoluteString == "https://id.kontentplus.com/saga/subscriptions")
    precondition(request.httpMethod == "POST" && !request.httpShouldHandleCookies)
    precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
    precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
    precondition(!defaults.dictionaryRepresentation().description.contains("example.org"))

    form.changeAddress()
    precondition(form.phase == .form)
    transport.replies = [["success": true], ["status": "confirmed"], ["error": "fixture"]]
    for _ in 1...4 {
      await form.join(using: transport)
      precondition(form.phase == .unavailable)
    }
    await form.join(using: RejectedSignup(.rateLimit))
    precondition(form.phase == .limited)
    await form.join(using: RejectedSignup(.providerRejected))
    precondition(form.phase == .unavailable)
    print(
      "Release email signup, consent, invalid input, opt-out, request isolation and retries passed."
    )
  }
}
