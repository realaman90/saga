import SwiftUI

/// The Settings window: the groups on the left, one page on the right, and now and then a card
/// that asks one thing.
struct SettingsView: View {
  static let size = CGSize(width: 920, height: 672)
  @ObservedObject var setup: Setup
  @ObservedObject var settings: Preferences
  @StateObject private var room: BrainRoom
  @ObservedObject var account: SagaAccount
  @ObservedObject var language: LanguageChoice
  /// The release list from before accounts. With an account, its switch is the one way to say yes.
  let releaseEmails: Bool
  @ObservedObject var version: NewVersion
  @ObservedObject var start: StartsWithMac
  @State private var signup: ReleaseSignup.Origin?
  @State private var settingUp: Bool

  init(
    setup: Setup, settings: Preferences, releaseEmails: Bool? = nil, room: BrainRoom? = nil,
    account: SagaAccount? = nil, language: LanguageChoice? = nil, version: NewVersion? = nil,
    start: StartsWithMac? = nil
  ) {
    self.language = language ?? .shared
    self.version = version ?? .shared
    self.start = start ?? .shared
    let account = account ?? .shared
    self.account = account
    self.setup = setup
    self.settings = settings
    self.releaseEmails = (releaseEmails ?? ReleaseSignup.enabled) && !account.offered
    _room = StateObject(wrappedValue: room ?? BrainRoom(settings))
    _settingUp = State(initialValue: !settings.configured)
  }

  var body: some View {
    VStack(spacing: 0) {
      Text("Saga Settings").font(.system(size: 13, weight: .heavy))
        .frame(maxWidth: .infinity).frame(height: 40)
        .overlay(alignment: .bottom) { NotebookColor.edge.frame(height: 1) }
        .accessibilityHidden(true)
      HStack(spacing: 0) {
        side
        page
      }
    }
    .foregroundStyle(NotebookColor.ink)
    .background(NotebookColor.sheet)
    .disabled(room.card != nil || account.card != nil || language.asked != nil)
    .overlay { RoomCard(room: room) }
    .overlay { AccountCard(account: account) }
    .overlay { LanguageCard(choice: language) }
    .frame(width: Self.size.width)
    .frame(minHeight: 480, maxHeight: .infinity)
    .ignoresSafeArea()
    .sheet(item: $signup) { origin in ReleaseEmailSheet(origin: origin) }
    .background { shortcuts }
    .onAppear {
      room.changed = { [weak setup] in setup?.updateControls() }
      setup.closing = { [weak room, weak account, weak language] in
        room?.close()
        account?.close()
        language?.cancel()
      }
      room.arrive()
    }
    .onChange(of: setup.section) { old, new in
      // Whoever leaves Brain isn't heard any more, and no late answer changes anything.
      if old == .brain { room.leave() }
      if new == .brain { room.arrive() }
    }
    .onChange(of: settings.configured) { _, ready in
      guard ready, settingUp else { return }
      settingUp = false
      // Offered once, after the first brain works, and never over another question.
      if releaseEmails, !settings.releaseOfferSeen, room.card == nil, room.after == nil {
        show(.setup)
      }
    }
  }

  private func show(_ origin: ReleaseSignup.Origin) {
    settings.markReleaseOfferSeen()
    signup = origin
  }

  /// ⌘W closes the window. While a card asks something, that goes first.
  private var shortcuts: some View {
    Button("Close") { if room.card == nil, account.card == nil, language.asked == nil { setup.closeSettings() } }
      .keyboardShortcut("w", modifiers: .command)
      .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
  }

  private var side: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 11) {
        Image(nsImage: SagaArtwork.icon).resizable().frame(width: 30, height: 30)
        Text("Saga").font(.system(size: 18, weight: .black))
      }.padding(.leading, 9).padding(.bottom, 12).accessibilityHidden(true)
      ForEach(Section.allCases.filter { $0 != .account || account.offered }) { section in
        let on = setup.section == section
        Button {
          if on, section == .brain { room.home() }
          room.after = nil
          setup.section = section
          if section == .talk { setup.checkAccess() }
        } label: {
          HStack {
            Text(translated(kept: section.rawValue)).font(.system(size: 13.5, weight: on ? .heavy : .semibold))
            Spacer(minLength: 0)
            if needs(section) {
              Circle().fill(NotebookColor.coral).frame(width: 7, height: 7)
                .accessibilityLabel("Needs you")
            }
          }
          .foregroundStyle(on ? .white : NotebookColor.ink)
          .padding(.horizontal, 11).frame(height: 33)
          .background(
            on ? NotebookColor.blue : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
          .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
      }
      Spacer()
      VStack(alignment: .leading, spacing: 14) {
        if let number = version.number {
          VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: translated("Saga \(number) is out")).font(.system(size: 13, weight: .heavy))
              .fixedSize(horizontal: false, vertical: true)
            Button("Download") { NewVersion.open() }.buttonStyle(LinkStyle())
          }
        }
        LanguageMenu(choice: language)
        if releaseEmails {
          Button("Emails about new versions") { show(.settings) }.buttonStyle(LinkStyle())
            .font(.system(size: 12))
        }
      }.padding(.leading, 9)
    }
    .padding(.horizontal, 9).padding(.top, 18).padding(.bottom, 20)
    .frame(width: 180).frame(maxHeight: .infinity)
    .background(NotebookColor.soft)
  }

  private func needs(_ section: Section) -> Bool {
    switch section {
    case .talk: setup.accessStep != .done
    case .brain: !settings.configured
    case .memory, .shortcuts, .account: false
    }
  }

  private var page: some View {
    VStack(spacing: 0) {
      group.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      // Said on every page, because what went off can be on another one.
      NewsBar(room: room)
    }
    .padding(.horizontal, 32).padding(.top, 22).padding(.bottom, 18)
  }

  private var group: some View {
    Group {
      switch setup.section {
      case .talk: TalkSettings(setup: setup, settings: settings, room: room, version: version, start: start)
      case .brain: BrainSettings(room: room)
      case .memory:
        VStack(alignment: .leading, spacing: 12) {
          BigTitle(text: translated("Memory"))
          MemorySettings(
            settings: settings, privacyHooks: MemorySettings.defaultPrivacyHooks(for: settings))
        }
      case .shortcuts: ShortcutSettings(setup: setup)
      case .account: AccountSettings(account: account)
      }
    }
  }
}
