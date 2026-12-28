import SwiftUI

/// Settings, Talk and see. The notch on top shows what every switch does, before anybody needs it.
struct TalkSettings: View {
  @ObservedObject var setup: Setup
  @ObservedObject var settings: Preferences
  @ObservedObject var room: BrainRoom
  @ObservedObject var version: NewVersion
  @ObservedObject var start: StartsWithMac
  @AppStorage("disableSagaVoice") private var mute = false
  @AppStorage("pinSagaDisplay") private var pin = false
  @State private var pet = DoodlePet.saved
  @State private var captions = CallConsent().provider
  @State private var glad = false
  @State private var smile: Task<Void, Never>?

  private var live: Bool { settings.mode == .native && !settings.isUniversalLive }
  private var company: String { settings.liveModel.provider.name }
  private var allowed: Bool { setup.accessStep == .done }
  private var state: NotchPreview.State {
    NotchPreview.State(
      allowed: allowed, hears: !mute && hears, sees: sees, hidden: settings.invisibleOnShare,
      loud: loud)
  }
  private var hears: Bool { live || settings.speech != nil || room.macHears }
  private var sees: Bool {
    live ? settings.talkSees ?? false : settings.sharing
  }
  private var loud: Bool { live && !settings.liveTextOnly }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      NotchPreview(state: state, glad: glad)
      FadingScroll {
        VStack(alignment: .leading, spacing: 0) {
          if !allowed { AccessCard(setup: setup, sees: settings.seesScreen).padding(.bottom, 14) }
          seeing
          hiding
          visitors
          speaking
          listening
          if let captions {
            SettingRow(
              title: translated("Captions through \(captions)"),
              detail: translated("\(captions) may hear the other people on a call you caption.")
            ) {
              Button("Stop allowing") {
                CallConsent().withdraw()
                self.captions = nil
              }.buttonStyle(PillStyle()).fixedSize()
            }
          }
          placing
          if start.offered { starting }
          if allowed { AccessRow(setup: setup) }
          SettingRow(
            title: translated("Spreadsheets I made"),
            detail: translated("They stay in a folder on this Mac.")
          ) {
            Button("Show them") { setup.showSheets() }.buttonStyle(PillStyle()).fixedSize()
          }
          if version.offered {
            SettingRow(
              title: translated("Look for new versions"),
              detail: translated(
                "Once a day I ask heysaga.app which Saga is the newest. It sees your internet address and nothing else about you."
              )
            ) {
              BlueSwitch(
                title: translated("Look for new versions"),
                on: Binding(get: { version.looks }, set: { version.setLooks($0) }))
            }
          }
          Said(
            live
              ? translated(
                "The microphone turns off by itself when it has been quiet for five minutes. A task that is running finishes first. Press Stop, use your shortcut or open Settings to end it."
              )
              : translated(
                "The microphone turns off by itself when it has been quiet for five minutes. A task can go on without it. Press Stop, use your shortcut or open Settings to end it."
              ),
            size: 13
          ).foregroundStyle(NotebookColor.quiet).padding(.vertical, 12)
            .overlay(alignment: .top) { NotebookColor.edge.frame(height: 1) }
        }
        .padding(.trailing, 6)
      }
    }
    .onChange(of: state) { old, new in
      // The permission card has its own answer. Only a switch gets a smile.
      if old.allowed == new.allowed { beGlad() }
    }
    .onAppear { start.refresh() }
    // Back from System Settings, maybe.
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
      start.refresh()
    }
    .onDisappear { smile?.cancel() }
  }

  private func beGlad() {
    smile?.cancel()
    glad = true
    smile = Task { @MainActor in
      do { try await Task.sleep(for: .milliseconds(1300)) } catch { return }
      glad = false
    }
  }

  // MARK: The switches

  @ViewBuilder private var seeing: some View {
    let title = translated("Let Saga see the screen")
    if live {
      SettingRow(
        title: title,
        detail:
          translated(
            "\(company) sees the window in front while it talks for me. I leave out what looks private, but something can slip through. What you type goes without pictures."
          )
          + (settings.clientDelegation
            ? " " + translated("\(settings.brain?.name ?? settings.active.name) gets those pictures too.") : "")
      ) {
        BlueSwitch(
          title: title,
          on: Binding(
            get: { settings.talkSees ?? false },
            // Off is off for everybody. On is for the ones named here.
            set: {
              settings.rememberTalkSees($0)
              if !$0 || settings.clientDelegation { settings.share($0) }
            }))
      }
    } else {
      // Also without a brain, or with one that can't look: a no said now counts for the next one.
      SettingRow(title: title, detail: Self.seeingWords(settings)) {
        HStack(spacing: 14) {
          if settings.seesScreen, settings.sharingStep != .ready {
            Button(settings.sharingStep == .imageModel ? "Pick another" : "Pick a brain") {
              setup.section = .brain
              room.open(.think)
              room.after = { [weak setup] in setup?.section = .talk }
            }.buttonStyle(PillStyle(strong: true)).fixedSize()
          }
          BlueSwitch(
            title: title, on: Binding(get: { settings.seesScreen }, set: { settings.share($0) }))
        }
      }
    }
  }

  /// Says no more and no less than what the code sends.
  static func seeingWords(_ settings: Preferences) -> String {
    // Each of these is a whole sentence, so they can follow one another in any language.
    let voice = " " + translated("It’s the same when you talk to me.")
    guard settings.seesScreen else {
      return translated("Off, I still read the app’s name and what its buttons, links and fields are called.")
        + voice
    }
    switch settings.sharingStep {
    case .ready: break
    case .imageModel: return translated("Your brain’s model can’t look at pictures. Pick one that can.")
    case .key, .model:
      return translated(
        "Whoever you pick as my brain gets pictures of your screen when you ask me something.")
    }
    let slips = " " + translated("I leave out what looks private, but something can slip through.")
    // Whoever finds the buttons can get the window in front as well.
    let finder = settings.usesVisualDecision ? settings.quick.provider?.name : nil
    if settings.isLocalTask {
      guard let finder else {
        return translated("Pictures stay on this Mac, with Ollama. I leave out what looks private.")
          + voice
      }
      return translated(
        "Ollama on this Mac gets the pictures. The front window can also go to \(finder), to find a button."
      ) + slips + voice
    }
    let brain = settings.brain?.name ?? settings.active.name
    let pictures =
      settings.brain == .company(.openRouter)
      ? translated("Pictures go to \(brain), and on to a company that runs the model.")
      : translated("Pictures go to \(brain).")
    let helper =
      finder.map {
        $0 == brain
          ? "" : " " + translated("The front window can also go to \($0), to find a button.")
      } ?? ""
    return pictures + helper + slips + voice
  }

  private var hiding: some View {
    SettingRow(
      title: translated("Hide it from screen share"),
      detail: settings.invisibleOnShare
        ? translated("In a call, only you see me and what I draw.")
        : translated("In a call, others see me when you share your screen.")
    ) {
      BlueSwitch(
        title: translated("Hide it from screen share"),
        on: Binding(
          get: { settings.invisibleOnShare },
          set: {
            settings.setInvisibleOnShare($0)
            setup.owner?.applyInvisibleOnShare($0)
          }))
    }
  }

  @ViewBuilder private var visitors: some View {
    SettingRow(
      title: translated("Let characters come by themselves"),
      detail: settings.charactersCome
        ? translated("An octopus when I’m busy for long, a frog when it’s done.")
        : translated("They only come when you ask me.")
    ) {
      BlueSwitch(
        title: translated("Let characters come by themselves"),
        on: Binding(
          get: { settings.charactersCome },
          set: {
            settings.setCharactersCome($0)
            if !$0 { setup.owner?.moments.leave() }
          }))
    }
    if let pet {
      Button(Self.forgetWords(pet)) {
        DoodlePet.saved = nil
        self.pet = nil
      }.buttonStyle(LinkStyle()).padding(.bottom, 13)
    }
  }

  private static func forgetWords(_ pet: DoodlePet) -> String {
    if let name = pet.called { return translated("Forget what \(name) looks like") }
    switch pet.kind {
    case .cat: return translated("Forget what your cat looks like")
    case .dog: return translated("Forget what your dog looks like")
    }
  }

  private var speaking: some View {
    SettingRow(
      title: translated("Answer out loud"),
      detail: live
        ? settings.liveTextOnly
          ? translated("\(company) hears you, and I write the answers.")
          : translated("\(company) hears you and speaks for me.")
        : translated("I write my answers. OpenAI or Gemini can say them.")
    ) {
      BlueSwitch(
        title: translated("Answer out loud"),
        on: Binding(
          get: { loud },
          set: { on in
            if live {
              settings.setLiveTextOnly(!on)
            } else {
              // Somebody has to do the talking.
              setup.section = .brain
              room.open(.talk)
            }
          }))
    }
  }

  private var listening: some View {
    VStack(alignment: .leading, spacing: 0) {
      SettingRow(title: translated("Listen to me"), detail: listeningWords) {
        BlueSwitch(
          title: translated("Listen to me"),
          on: Binding(
            get: { !mute && hears },
            set: {
              mute = !$0
              setup.updateControls()
            })
        ).disabled(!hears)
      }
      HStack(spacing: 18) {
        Button("Change who listens") {
          setup.section = .brain
          room.open(.listen)
        }.buttonStyle(LinkStyle())
        Button("Microphone access") { setup.openPane("Privacy_Microphone") }.buttonStyle(LinkStyle())
        if !live, settings.speech == nil {
          Button("Speech access") { setup.openPane("Privacy_SpeechRecognition") }
            .buttonStyle(LinkStyle())
        }
      }.padding(.bottom, 13)
    }
  }
  private var listeningWords: String {
    if live { return translated("When you start, \(company) hears you until you stop.") }
    guard let speech = settings.speech else {
      if let other = room.otherTongue {
        let names = Locale(identifier: SagaLanguage.code)
        let heard = names.localizedString(forLanguageCode: other) ?? other
        let mine = names.localizedString(forLanguageCode: SagaLanguage.code) ?? SagaLanguage.code
        return translated("This Mac only understands \(heard) when you talk. For \(mine), let somebody else listen.")
      }
      return hears
        ? translated("This Mac turns your voice into words. Your brain only gets the words.")
        : translated("This Mac doesn’t know your language. Somebody else can listen, or you type.")
    }
    guard let provider = speech.provider else {
      return translated("Ollama turns your voice into words on this Mac. Your brain only gets the words.")
    }
    return translated("\(provider.name) hears you while I listen. Your brain only gets the words.")
  }

  private var starting: some View {
    let title = translated("Start Saga with the Mac")
    let detail =
      switch start.state {
      case .on: translated("As soon as you log in, I’m ready in the background.")
      case .off: translated("I’m only here after you open me.")
      case .refused: translated("I’m switched off in System Settings. The switch takes you there.")
      }
    return SettingRow(title: title, detail: detail) {
      BlueSwitch(title: title, on: Binding(get: { start.state == .on }, set: { start.set($0) }))
    }
  }

  private var placing: some View {
    SettingRow(
      title: translated("Follow me to the screen I’m using"),
      detail: translated("Drag me anywhere. I come along when you need me, then go back.")
    ) {
      HStack(spacing: 14) {
        Button("Back to the middle") { setup.owner?.dockToNotch() }
          .buttonStyle(PillStyle()).fixedSize()
        BlueSwitch(
          title: translated("Follow me to the screen I’m using"),
          on: Binding(
            get: { !pin },
            set: {
              pin = !$0
              setup.updateControls()
            }))
      }
    }
  }
}

// MARK: - The notch on top

struct NotchPreview: View {
  struct State: Equatable {
    var allowed = true
    var hears = true
    var sees = false
    var hidden = false
    var loud = false

    /// What the notch says.
    var inside: String {
      if !hears { return translated("Type to me") }
      return loud ? translated("Hi, I’m listening") : translated("I’ll answer in writing")
    }
    /// What is true right now, under it.
    var under: String {
      if !allowed { return translated("I can’t press or see anything yet") }
      if hidden {
        return sees
          ? translated("I see your screen. Only you can see me") : translated("Only you can see me")
      }
      if sees {
        return hears
          ? translated("I can hear you and see your screen") : translated("I can see your screen")
      }
      return hears
        ? translated("I can hear you, not see your screen")
        : translated("I can’t hear you or see your screen")
    }
  }
  let state: State
  var glad = false
  /// Dashed eyes say once that hiding was switched on, as in the notch. The outline and the words
  /// stay for as long as it is on.
  @State private var telling = false
  @Still private var still
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 4) {
        LiveFace(
          mood: glad ? .confirm : state.hears ? .listening : .idle, level: state.loud ? 0.4 : 0,
          amber: state.sees && state.allowed, hidden: telling, width: 104)
        Text(state.inside).font(.system(size: 18, weight: .heavy)).foregroundStyle(.white)
          .frame(maxWidth: .infinity, alignment: .leading).id(state.inside)
          .transition(still ? .identity : .opacity)
      }
      .padding(.horizontal, 20).frame(width: 372, height: 88)
      .background(Night.black, in: NotchShape(radius: 26))
      .overlay {
        if state.hidden {
          NotchShape(radius: 26)
            .stroke(.white.opacity(0.75), style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
        }
      }
      .opacity(state.hidden ? 0.86 : 1)
      Spacer(minLength: 0)
      Text(state.under).font(.system(size: 14.5, weight: .heavy))
        .foregroundStyle(scheme == .dark ? .white : Color(nsColor: Pen.navy))
        .id(state.under).transition(still ? .identity : .opacity)
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity).frame(height: 138)
    .background(
      LinearGradient(
        colors: scheme == .dark
          ? [Color(.sRGB, red: 0.05, green: 0.12, blue: 0.29), Color(.sRGB, red: 0.13, green: 0.29, blue: 0.53)]
          : [Color(.sRGB, red: 0.56, green: 0.78, blue: 1), Color(.sRGB, red: 0.84, green: 0.93, blue: 1)],
        startPoint: .top, endPoint: .bottom),
      in: RoundedRectangle(cornerRadius: 18, style: .continuous)
    )
    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    .animation(still ? nil : .easeOut(duration: 0.22), value: state)
    .onChange(of: state.hidden) { _, hidden in telling = hidden }
    .task(id: telling) {
      guard telling else { return }
      do { try await Task.sleep(for: RiveNotchAdapter.hiddenMoment) } catch { return }
      telling = false
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(translated("Saga now: \(state.inside). \(state.under)"))
  }
}

// MARK: - What the Mac allows

/// Nothing works without these two, so they come first until they are there.
private struct AccessCard: View {
  @ObservedObject var setup: Setup
  let sees: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .center, spacing: 14) {
        VStack(alignment: .leading, spacing: 4) {
          Text("Your Mac has to allow me first").font(.system(size: 16, weight: .heavy))
          Said(
            setup.permissionHint
              ? translated("Already on? Then check that the list shows this copy of Saga.")
              : translated("I show you where. You drag me into the list and turn the switch on."), size: 13.5)
          if !setup.grants.screen, sees {
            Said(AccessStep.seeing, size: 13.5)
          }
        }
        Spacer(minLength: 0)
        Button("Show me") { setup.showGuide() }.buttonStyle(BigButton(wide: false))
      }
      HStack(spacing: 22) {
        item(
          translated("Press buttons and type"), setup.grants.control,
          spoken: setup.grants.control
            ? translated("Press buttons and type, allowed")
            : translated("Press buttons and type, not allowed yet"))
        item(
          translated("See the screen"), setup.grants.screen,
          spoken: setup.grants.screen
            ? translated("See the screen, allowed") : translated("See the screen, not allowed yet"))
        Spacer(minLength: 0)
        Button("Show this copy in Finder") { setup.reveal() }.buttonStyle(LinkStyle())
          .help(setup.permissionBundle.path)
      }
    }
    .padding(16)
    .background(NotebookColor.marker, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
  }
  private func item(_ title: String, _ on: Bool, spoken: String) -> some View {
    HStack(spacing: 7) {
      if on { PenTick() } else { Circle().stroke(lineWidth: 1.8).frame(width: 11, height: 11) }
      Text(title).font(.system(size: 13, weight: .bold))
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(spoken)
  }
}

private struct AccessRow: View {
  @ObservedObject var setup: Setup
  var body: some View {
    SettingRow(
      title: translated("What this Mac allows me"),
      detail: translated(
        "Pressing buttons, typing, and seeing the screen. You can take it back in System Settings.")
    ) {
      Menu("Manage") {
        Button("Pressing buttons and typing") { setup.openPane("Privacy_Accessibility") }
        Button("Seeing the screen") { setup.openPane("Privacy_ScreenCapture") }
        Divider()
        Button("Show this copy in Finder") { setup.reveal() }
      }.fixedSize()
    }
  }
}
