import SwiftUI

// No account lookup, installation ID, or provider credentials. Only Join submits.
@MainActor final class ReleaseSignup: ObservableObject {
  enum Origin: String, Identifiable {
    case setup, settings
    var id: String { rawValue }
  }
  enum Phase: Equatable {
    case form, sending, checkInbox, invalid, limited, unavailable
    var message: String? {
      switch self {
      case .invalid: return translated("Enter a valid email address.")
      case .limited: return translated("Too many requests. Please try again later.")
      case .unavailable: return translated("Couldn’t reach the signup service. Try again later in Settings.")
      default: return nil
      }
    }
  }

  static var enabled: Bool {
    Bundle.main.object(forInfoDictionaryKey: "SagaReleaseEmails") as? Bool == true
  }
  static let endpoint = URL(string: "https://id.kontentplus.com/saga/subscriptions")!
  @Published var email = "" {
    didSet { if phase.message != nil { phase = .form } }
  }
  @Published private(set) var phase: Phase = .form

  static func request(for value: String) throws -> URLRequest {
    guard let address = EmailAddress.clean(value) else { throw URLError(.badURL) }
    var request = URLRequest(
      url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
    request.httpMethod = "POST"
    request.httpShouldHandleCookies = false
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.httpBody = try JSONSerialization.data(withJSONObject: [
      "email": address, "consent": "saga-release-emails-v1",
    ])
    return request
  }

  func join(using transport: Transport) async {
    guard phase != .sending, phase != .checkInbox, !Task.isCancelled else { return }
    guard let request = try? Self.request(for: email) else {
      phase = .invalid
      return
    }
    phase = .sending
    let result: Phase
    do {
      let reply = try await transport.send(request, hasImage: false)
      result =
        reply["status"] as? String == "check_email" && reply.absentOrNull("error")
        ? .checkInbox : .unavailable
    } catch Stop.rateLimit {
      result = .limited
    } catch {
      result = .unavailable
    }
    phase = Task.isCancelled ? .form : result
  }

  func changeAddress() {
    if phase == .checkInbox { phase = .form }
  }
}

struct ReleaseEmailSheet: View {
  let origin: ReleaseSignup.Origin
  @Environment(\.dismiss) private var dismiss
  @StateObject private var form = ReleaseSignup()
  @State private var submission: UUID?
  @FocusState private var editing: Bool

  var body: some View {
    VStack(spacing: 16) {
      Image(nsImage: SagaArtwork.icon).resizable().frame(width: 64, height: 64)
        .accessibilityHidden(true)
      if form.phase == .checkInbox {
        Text("Check your inbox").font(.title.bold())
        Text(
          verbatim: translated(
            "If you’re new to the list, look for a message from sagasub@kontentplus.com at \(form.email). The link is valid for 24 hours."
          )
        )
        .foregroundStyle(.secondary).textSelection(.enabled)
        Button("Change email address") {
          form.changeAddress()
          editing = true
        }.buttonStyle(.link)
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
          .buttonStyle(.borderedProminent).controlSize(.large)
      } else {
        Text(origin == .setup ? "Saga is ready" : "Get release emails").font(.title.bold())
        Text("Get release notes and a download link when a new version of Saga ships.")
          .foregroundStyle(.secondary)
        VStack(alignment: .leading, spacing: 7) {
          Text("Email address").fontWeight(.medium)
          HStack(spacing: 10) {
            TextField("", text: $form.email, prompt: Text(verbatim: "you@example.com"))
              .accessibilityLabel("Email address").autocorrectionDisabled()
              .focused($editing).disabled(form.phase == .sending)
            Button(form.phase == .sending ? "Joining…" : "Join") {
              guard submission == nil else { return }
              submission = UUID()
            }
            .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            .disabled(form.email.isEmpty || submission != nil)
          }.controlSize(.large)
          if let message = form.phase.message {
            Text(message).font(.callout).foregroundStyle(.red)
          }
        }.multilineTextAlignment(.leading)
        Text(
          "KontentPlus will email a confirmation link. Once you confirm, Saga’s maintainer receives your address. Unsubscribe anytime."
        )
        .font(.callout).foregroundStyle(.secondary)
        Button(origin == .setup ? "Continue without signing up" : "Back to Settings") {
          dismiss()
        }.buttonStyle(.link).keyboardShortcut(.cancelAction)
      }
    }
    .multilineTextAlignment(.center).padding(32).frame(width: 446)
    .task(id: submission) {
      guard submission != nil else { return }
      await form.join(using: Network())
      submission = nil
    }
  }
}
