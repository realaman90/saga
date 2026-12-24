import SwiftUI

/// Everything about the account: signing in with Google or an email code, and what comes after. It is
/// a page in Settings, and it fills the welcome at the first start.
struct AccountSettings: View {
  @ObservedObject var account: SagaAccount
  /// Leaves the welcome. Nil in Settings.
  var goOn: (() -> Void)?
  @State private var code = ""
  @FocusState private var typing: Bool

  var body: some View {
    ScrollView {
      VStack(alignment: side, spacing: 0) {
        switch account.step {
        case .unknown: Color.clear.frame(height: 1)
        case .locked: locked
        case .out:
          if let goOn {
            start(translated("Hi, I’m Saga."), Self.hello) { without(goOn) }
          } else {
            start(translated("You’re not signed in"), Self.why) { EmptyView() }
          }
        case .notThrough:
          start(translated("That didn’t go through"), translated("Nothing was saved. Want to try again?")) {
            if let goOn {
              without(goOn)
            } else {
              Button("Not now") { account.cancel() }.buttonStyle(LinkStyle()).padding(.top, 8)
            }
          }
        case .browser: browser
        case .email: email
        case .code: six
        case .codeOld: renew(translated("That code is too old"), translated("They last ten minutes."))
        case .codeSpent:
          renew(
            translated("Let’s use a new code"),
            translated("That was five wrong tries, so the old one is closed."))
        case .signedIn: if let owner = account.owner { signedIn(owner) }
        case .gone(let address): gone(address)
        }
      }
      .multilineTextAlignment(goOn == nil ? .leading : .center)
      .frame(maxWidth: .infinity, alignment: goOn == nil ? .topLeading : .top)
    }
    .scrollBounceBehavior(.basedOnSize)
    .overlay(alignment: .topTrailing) {
      if goOn == nil { AccountFace(account: account, width: 118).offset(y: -22) }
    }
    .onAppear { account.arrive() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
      // Back from an email, where they may have stopped the news.
      if account.step == .signedIn { account.arrive() }
    }
    .onChange(of: account.step) { code = "" }
    .onChange(of: account.wrong) { code = "" }
    .onChange(of: account.again) { code = "" }
    .onChange(of: account.line) { _, line in
      if let line { AccessibilityNotification.Announcement(line).post() }
    }
  }

  /// The welcome stands in the middle of its window, a page in Settings starts at the left.
  private var side: HorizontalAlignment { goOn == nil ? .leading : .center }
  private var edge: Alignment { goOn == nil ? .leading : .center }

  private static let hello = translated(
    "Sign up or sign in if you like. An account is only your email, so you can hear about new versions. I work the same without one."
  )
  private static let why =
    translated("I work the same either way. An account is only your email, so you can hear about new versions.")
    + "\n\n" + translated("What you ask, your keys and your screen never go there.")

  // MARK: Parts

  private func words(_ title: String, _ text: String) -> some View {
    VStack(alignment: side, spacing: 9) {
      BigTitle(text: title)
      if !text.isEmpty { Said(text, size: 14.5).foregroundStyle(NotebookColor.quiet) }
    }
    .frame(maxWidth: 430, alignment: edge)
  }

  @ViewBuilder private var trouble: some View {
    if let line = account.line {
      HStack(alignment: .top, spacing: 9) {
        Sketch(kind: .loop, size: 18)
        Said(line, size: 14)
      }
      .frame(maxWidth: 430, alignment: edge).padding(.top, 16)
      .accessibilityElement(children: .combine)
    }
  }

  private var locked: some View {
    VStack(alignment: side, spacing: 0) {
      words(
        translated("I can’t open your keychain"),
        translated("Your sign-in is in there. Unlock it, then I’ll look again."))
      Button("Look again") { account.arrive() }.buttonStyle(BigButton(wide: false))
        .disabled(account.busy).padding(.top, 24)
    }
  }

  private func start<More: View>(
    _ title: String, _ text: String, @ViewBuilder more: () -> More
  ) -> some View {
    VStack(alignment: side, spacing: 0) {
      words(title, text)
      VStack(alignment: side, spacing: 10) {
        Group {
          let email = Button { account.email() } label: {
            Label("Continue with email", systemImage: "envelope.fill")
          }
          if account.hasGoogle {
            if !account.googleOff {
              Button("Continue with Google") { account.google() }.buttonStyle(GoogleButton())
            }
            email.buttonStyle(OutlineButton())
          } else {
            email.buttonStyle(BigButton())
          }
        }.disabled(account.busy)
        // Going on without an account never waits for the server.
        more()
      }
      .frame(width: 300).padding(.top, 24)
      trouble
    }
  }

  private func without(_ goOn: @escaping () -> Void) -> some View {
    Button("Go on without an account", action: goOn).buttonStyle(PlainPill())
  }

  private var browser: some View {
    VStack(alignment: side, spacing: 0) {
      words(translated("Finish in your browser"), translated("I’ll wait here."))
      HStack(spacing: 18) {
        Button("Open it again") { account.openAgain() }.buttonStyle(BigButton(wide: false))
        Button("Cancel") { account.cancel() }.buttonStyle(LinkStyle())
          .keyboardShortcut(.cancelAction)
      }.padding(.top, 24)
      trouble
    }
  }

  private var email: some View {
    VStack(alignment: side, spacing: 0) {
      words(translated("What’s your email?"), translated("I’ll send you a code. No password."))
      TextField(
        "", text: $account.address,
        prompt: Text(verbatim: "you@example.com").foregroundStyle(NotebookColor.quiet)
      )
      .textFieldStyle(.plain).textContentType(.emailAddress).autocorrectionDisabled()
      .multilineTextAlignment(.leading)
      .focused($typing).onSubmit { account.sendCode() }
      .font(.system(size: 16, weight: .medium)).padding(.horizontal, 16).frame(width: 360, height: 48)
      .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(NotebookColor.edge, lineWidth: 2))
      .accessibilityLabel("Email").padding(.top, 24)
      if let guess = account.guess {
        HStack(spacing: 10) {
          Said(translated("Did you mean **\(guess)**?"), size: 14)
          Button("Yes") { account.sendCode(meant: guess) }.buttonStyle(PillStyle())
            .accessibilityLabel("Yes, use \(guess)")
        }.padding(.top, 14)
      }
      trouble
      HStack(spacing: 18) {
        Button(account.busy ? "Sending…" : "Send me a code") { account.sendCode() }
          .buttonStyle(BigButton(wide: false)).disabled(account.busy || account.address.isEmpty)
        Button("Back") { account.cancel() }.buttonStyle(LinkStyle()).keyboardShortcut(.cancelAction)
      }.padding(.top, 20)
    }
    .onAppear { typing = true }
  }

  private var six: some View {
    VStack(alignment: side, spacing: 0) {
      words(
        account.toBeSure ? translated("Is this you?") : translated("Check your email"),
        account.toBeSure
          ? translated("To be sure, type the six digits from my email to **\(account.address)**.")
          : translated("Type the six digits from my email to **\(account.address)**."))
      // While it checks, the digits stay as they are. Turning the field off would take the cursor away.
      CodeBoxes(code: Binding(get: { code }, set: { if !account.busy { code = $0 } })) {
        account.check($0)
      }
      .opacity(account.busy ? 0.5 : 1).padding(.top, 24)
      trouble
      if code.count == 6, account.line != nil, !account.busy {
        Button("Try again") { account.check(code) }.buttonStyle(PillStyle()).padding(.top, 12)
      }
      HStack(spacing: 20) {
        SendAgain(account: account) { wait in
          Button(wait.map { "Send it again in \($0) s" } ?? "Send it again") { account.sendAgain() }
            .buttonStyle(LinkStyle()).monospacedDigit()
        }
        Button(account.toBeSure ? "It’s not me" : "Change address") {
          account.toBeSure ? account.cancel() : account.email()
        }.buttonStyle(LinkStyle())
      }.padding(.top, 22)
    }
  }

  private func renew(_ title: String, _ text: String) -> some View {
    VStack(alignment: side, spacing: 0) {
      words(title, text)
      HStack(spacing: 18) {
        SendAgain(account: account) { wait in
          Button(wait.map { "Send a new one in \($0) s" } ?? "Send a new one") { account.sendAgain() }
            .buttonStyle(BigButton(wide: false)).monospacedDigit()
        }
        Button("Not now") { goOn.map { $0() } ?? account.cancel() }.buttonStyle(LinkStyle())
      }.padding(.top, 24)
      trouble
    }
  }

  private func who(_ address: String, _ how: String?) -> some View {
    HStack(spacing: 14) {
      Text(address.prefix(1).uppercased()).font(.system(size: 21, weight: .black))
        .foregroundStyle(.white).frame(width: 48, height: 48)
        .background(NotebookColor.blue, in: Circle()).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 3) {
        Text(verbatim: address).font(.system(size: 16, weight: .heavy))
          .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
          .overlay {
            if how == nil {
              PenLine(strokes: { size in
                [
                  Pen.Stroke(
                    points: Pen.curve(
                      [
                        CGPoint(x: -5, y: size.height * 0.62),
                        CGPoint(x: size.width / 2, y: size.height * 0.42),
                        CGPoint(x: size.width + 6, y: size.height * 0.56),
                      ], steps: 8), width: 4, edge: 0)
                ]
              })
            }
          }
        if let how {
          Text(how).font(.system(size: 13, weight: .medium)).foregroundStyle(NotebookColor.quiet)
        }
      }
    }
    .frame(maxWidth: 470, alignment: edge)
  }

  private func signedIn(_ owner: AccountOwner) -> some View {
    VStack(alignment: side, spacing: 0) {
      words(account.welcome ? translated("You’re in") : translated("Your account"), "")
      who(owner.email, owner.how).padding(.top, 20).padding(.bottom, 42)
      SettingRow(
        title: translated("Tell me about new versions"),
        detail: translated("One email when there is something new.")
      ) {
        BlueSwitch(
          title: translated("Tell me about new versions"),
          on: Binding(get: { owner.news }, set: { account.setNews($0) }))
      }.disabled(account.busy)
      Group {
        if let goOn {
          Button("Let’s go", action: goOn).buttonStyle(BigButton()).keyboardShortcut(.defaultAction)
        } else {
          HStack(spacing: 18) {
            Button {
              account.signOut()
            } label: {
              Text("Sign out").frame(minWidth: 88)
            }
            .buttonStyle(OutlineButton()).fixedSize()
            Button("Delete my account") { account.askToDelete() }.buttonStyle(LinkStyle())
            Spacer()
          }.disabled(account.busy)
        }
      }
      .padding(.top, 18).overlay(alignment: .top) { NotebookColor.edge.frame(height: 1) }
      trouble
    }
  }

  private func gone(_ address: String) -> some View {
    VStack(alignment: side, spacing: 0) {
      words(translated("Your account is gone"), translated("Everything on this Mac is still here."))
      who(address, nil).padding(.top, 22)
      Button("OK") { account.done() }.buttonStyle(BigButton(wide: false))
        .keyboardShortcut(.defaultAction).padding(.top, 26)
    }
  }
}

/// Saga looks in from the top, the way it lives at the top of the screen.
struct AccountFace: View {
  @ObservedObject var account: SagaAccount
  let width: CGFloat

  var body: some View {
    ZStack {
      NotchShape(radius: width * 0.254).fill(Night.black)
      LiveFace(mood: mood, gaze: gaze, width: width).offset(y: -2)
    }
    .frame(width: width * 1.254, height: width * 0.847).accessibilityHidden(true)
  }
  private var mood: NotchMotionState {
    if account.welcome { return .confirm }
    return account.step == .browser || account.busy ? .thinking : .idle
  }
  private var gaze: CGPoint {
    switch account.step {
    case .email, .code: CGPoint(x: -0.8, y: 0.8)
    default: CGPoint(x: -0.3, y: 0.3)
    }
  }
}

/// Counts down until another code can be sent.
private struct SendAgain<Label: View>: View {
  @ObservedObject var account: SagaAccount
  @ViewBuilder let label: (Int?) -> Label
  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { clock in
      let left = Int((account.again?.timeIntervalSince(clock.date) ?? 0).rounded(.up))
      label(left > 0 ? left : nil).disabled(left > 0 || account.busy)
    }
  }
}

/// A quiet button with a line around it.
private struct OutlineButton: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    BigButton(look: .soft).makeBody(configuration: configuration)
      .pillLine()
  }
}

/// As big as the buttons above it, so nobody has to look for it.
private struct PlainPill: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 14, weight: .heavy)).multilineTextAlignment(.center)
      .padding(.horizontal, 20).padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 42)
      .background(NotebookColor.soft, in: Capsule()).contentShape(Capsule())
      .opacity(configuration.isPressed ? 0.7 : 1)
  }
}

/// Six boxes for one number. It is one field, so pasting and filling in work.
struct CodeBoxes: View {
  @Binding var code: String
  let full: (String) -> Void
  @FocusState private var typing: Bool

  /// Only digits, at most six. A whole code that is pasted takes the place of what was there.
  static func digits(_ text: String, after old: String) -> String {
    let all = text.filter { ("0"..."9").contains($0) }
    return String(all.count >= old.count + 6 ? all.suffix(6) : all.prefix(6))
  }

  var body: some View {
    let typed = Array(code)
    ZStack {
      HStack(spacing: 9) {
        ForEach(0..<6, id: \.self) { place in
          let here = typing && place == min(typed.count, 5)
          Text(place < typed.count ? String(typed[place]) : "")
            .font(.system(size: 25, weight: .black)).monospacedDigit()
            .frame(width: 50, height: 60)
            .background(NotebookColor.soft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(
              RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(here ? NotebookColor.blue : NotebookColor.edge, lineWidth: here ? 2.5 : 1.5))
        }
      }.accessibilityHidden(true)
      TextField("", text: $code).textFieldStyle(.plain).textContentType(.oneTimeCode)
        .font(.system(size: 25)).frame(height: 60).focused($typing)
        // There, but not seen: the boxes show what it holds.
        .opacity(0.02).accessibilityLabel("Six-digit code")
    }
    .frame(width: 345).contentShape(Rectangle()).onTapGesture { typing = true }
    .onAppear { typing = true }
    .onChange(of: code) { old, new in
      let digits = Self.digits(new, after: old)
      if digits != new { return code = digits }
      if digits.count == 6, digits != old { full(digits) }
    }
  }
}

// MARK: - The question before deleting

struct AccountCard: View {
  @ObservedObject var account: SagaAccount

  var body: some View {
    HangingCard(card: account.card) { card, low in
      VStack(spacing: 15) {
        switch card {
        case .delete:
          if !low { LiveFace(gaze: CGPoint(x: 0, y: 0.8), width: 116) }
          CardTitle(title: translated("Delete your account?"), text: "")
          HStack(alignment: .top, spacing: 26) {
            list(
              translated("Goes"),
              [translated("Your email"), translated("Your sign-in"), translated("Your news choice")])
            list(
              translated("Stays on this Mac"),
              [translated("Your keys"), translated("What I remember"), translated("Your settings")])
          }.padding(.vertical, 4)
          Said(
            translated("If you ever stopped our emails, we keep only that note, so nobody writes to you again."),
            size: 13
          )
          .foregroundStyle(Night.quiet).multilineTextAlignment(.center)
          VStack(spacing: 9) {
            Button(account.busy ? "Deleting…" : "Delete my account") { account.delete() }
              .buttonStyle(BigButton(look: .night))
            Button("Keep it") { account.dismissCard() }.buttonStyle(BigButton(look: .nightSoft))
              .keyboardShortcut(.cancelAction)
          }.disabled(account.busy)
        case .notDeleted:
          if !low { LiveFace(amber: true, width: 116) }
          CardTitle(
            title: translated("That didn’t go through"),
            text: translated(
              "Your account may still be there. Try again when you’re back online. I keep working until then."))
          Button("OK") { account.dismissCard() }.buttonStyle(BigButton(look: .night))
            .keyboardShortcut(.defaultAction)
        }
      }
    }
  }

  private func list(_ title: String, _ things: [String]) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.system(size: 14, weight: .heavy))
      ForEach(things, id: \.self) { Text($0).font(.system(size: 13.5)).foregroundStyle(Night.quiet) }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}
