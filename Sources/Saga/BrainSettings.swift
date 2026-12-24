import SwiftUI

/// Settings, Brain: who does which of the four jobs, and everything needed to change that.
struct BrainSettings: View {
  @ObservedObject var room: BrainRoom

  var body: some View {
    Group {
      switch room.page {
      case .jobs: JobsPage(room: room, settings: room.settings)
      case .pick(let job): PickPage(room: room, settings: room.settings, job: job)
      case .models(let job): ModelsPage(room: room, settings: room.settings, job: job)
      case .name(let job): NamePage(room: room, job: job)
      case .keys: KeysPage(room: room, settings: room.settings)
      case .checks: ChecksPage(room: room, settings: room.settings)
      case .last: LastPage(room: room, settings: room.settings)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

/// Back to where this page came from.
struct Crumb: View {
  let title: String
  let back: () -> Void
  var body: some View {
    Button(action: back) {
      HStack(spacing: 7) {
        Image(systemName: "chevron.left").font(.system(size: 11, weight: .heavy))
        Text(title).font(.system(size: 13, weight: .bold))
      }.contentShape(Rectangle())
    }
    .buttonStyle(.plain).keyboardShortcut("[", modifiers: .command)
    .accessibilityLabel("Back to \(title)")
  }
}

/// What just changed, in plain words. It stays until it is put away or something else happens.
struct NewsBar: View {
  @ObservedObject var room: BrainRoom
  var body: some View {
    if let news = room.news, !news.text.isEmpty {
      HStack(alignment: .center, spacing: 14) {
        Said(news.text, size: 13)
        Spacer(minLength: 0)
        Button("OK") { room.dismissNews() }.buttonStyle(PillStyle()).fixedSize()
      }
      .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 9)
      .foregroundStyle(NotebookColor.ink)
      .background(NotebookColor.marker, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      .padding(.top, 8)
      .accessibilityElement(children: .contain)
    }
  }
}

// MARK: - Who does what

private struct JobsPage: View {
  @ObservedObject var room: BrainRoom
  @ObservedObject var settings: Preferences
  @State private var over: Job?
  @Still private var still

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline) {
        BigTitle(text: translated("Who does what"))
        Spacer()
        if room.news?.undo != nil {
          Button("Undo") { room.undo() }.buttonStyle(LinkStyle())
            .keyboardShortcut("z", modifiers: .command)
        }
      }
      FadingScroll {
        VStack(alignment: .leading, spacing: 0) {
          setups.padding(.top, 2).padding(.bottom, 14)
          ForEach(Array(Job.allCases.enumerated()), id: \.element) { index, job in
            row(job, index)
          }
          links.padding(.top, 12)
        }
        // The pen goes round the outside of a card.
        .padding(.horizontal, 12)
      }
      .padding(.horizontal, -12)
      // In a low window the last row can be just out of sight.
      .scrollIndicatorsFlash(onAppear: true)
    }
  }

  private var setups: some View {
    HStack(alignment: .top, spacing: 11) {
      ForEach(ReadyMade.offered(settings)) { ready in
        let on = ready.isOn(settings)
        Button { room.setUp(ready) } label: {
          VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: -7) {
              ForEach(ready.helpers(settings)) { LogoTile(helper: $0, size: 34) }
              if let face = ready.face {
                JobFace(job: face, width: 48).padding(.leading, 15)
              }
              Spacer(minLength: 0)
              if room.busy == ready { ProgressView().controlSize(.small) }
            }
            .frame(height: 36)
            Text(ready.title).font(.system(size: 15, weight: .heavy)).lineSpacing(-1)
              .fixedSize(horizontal: false, vertical: true).padding(.top, 9)
            Text(ready.needs(settings)).font(.system(size: 12.5, weight: .medium))
              .foregroundStyle(NotebookColor.quiet)
              .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            Spacer(minLength: 0)
          }
          .multilineTextAlignment(.leading)
          .padding(13)
          .frame(maxWidth: .infinity, minHeight: 134, alignment: .topLeading)
        }
        .buttonStyle(TileStyle(radius: 18))
        .ringed(on && room.busy == nil)
        .disabled(room.busy != nil)
        .accessibilityLabel(ready.title + ". " + ready.needs(settings))
        .accessibilityAddTraits(on ? .isSelected : [])
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .accessibilityElement(children: .contain).accessibilityLabel("Fill in all four at once")
  }

  private func row(_ job: Job, _ index: Int) -> some View {
    let line = room.line(job)
    let face: Job? = job == .talk && line.helper == nil ? nil : job
    return HStack(spacing: 0) {
      Group {
        if over == job, !still, face != nil {
          LiveJobFace(job: job, glad: room.glad)
        } else {
          JobFace(job: face)
        }
      }.frame(width: 70, height: 50)
      VStack(alignment: .leading, spacing: 3) {
        Text(job.title).font(.system(size: 16.5, weight: .heavy))
        Text(job.detail).font(.system(size: 13, weight: .medium)).foregroundStyle(NotebookColor.quiet)
      }.padding(.leading, 15)
      Spacer(minLength: 8)
      HStack(spacing: 10) {
        if let helper = line.helper { LogoTile(helper: helper, size: 34) }
        VStack(alignment: .leading, spacing: 3) {
          Text(line.name).font(.system(size: 14.5, weight: .heavy)).lineLimit(1)
          mark(line.mark)
        }
        if job == .quick, room.current(.quick) == nil, settings.brain?.isPlan == true,
          !settings.nativePreset
        {
          Button("+ Clef") { room.open(.quick, at: .company(.ollama)) }.buttonStyle(ExtraStyle())
            .padding(.leading, 2).accessibilityLabel("Add Clef for quick decisions")
        }
        Spacer(minLength: 0)
      }
      .frame(width: 268, alignment: .leading)
      .id(line.name + String(room.filled))
      .transition(still ? .identity : .opacity.combined(with: .offset(y: 7)))
      .animation(still ? nil : .easeOut(duration: 0.28).delay(0.15 + 0.2 * Double(index)), value: room.filled)
      Button("Change") { room.open(job) }.buttonStyle(ChangeStyle())
        .accessibilityLabel("Change: \(job.title)")
    }
    .frame(height: 84)
    .overlay(alignment: .top) { NotebookColor.edge.frame(height: 1) }
    .contentShape(Rectangle())
    .onHover { over = $0 ? job : over == job ? nil : over }
    .accessibilityElement(children: .contain)
  }

  @ViewBuilder private func mark(_ mark: JobLine.Mark) -> some View {
    let words = { (text: String) in
      Text(text).font(.system(size: 13, weight: .medium)).lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
    }
    switch mark {
    case .good(let text):
      HStack(spacing: 5) {
        PenTick()
        words(text).foregroundStyle(NotebookColor.quiet)
      }
    case .bad(let text):
      Text(text).font(.system(size: 13, weight: .heavy)).lineLimit(2)
        .padding(.horizontal, 6).padding(.vertical, 1)
        .background(NotebookColor.marker, in: RoundedRectangle(cornerRadius: 5))
    case .plain(let text): words(text).foregroundStyle(NotebookColor.quiet)
    }
  }

  private var links: some View {
    HStack(spacing: 20) {
      Button("Your keys") { room.openKeys() }.buttonStyle(LinkStyle())
      if settings.isReady, !settings.nativePreset {
        Button("Do they work?") { room.openChecks() }.buttonStyle(LinkStyle())
      }
      if settings.latest != nil {
        Button("The last task") { room.openLast() }.buttonStyle(LinkStyle())
      }
      Spacer()
    }
  }
}

/// A row's face comes alive while the mouse is on it.
private struct LiveJobFace: View {
  let job: Job
  let glad: Bool
  var body: some View {
    ZStack {
      NotchShape(radius: 17).fill(Night.black)
      LiveFace(
        mood: glad ? .confirm : job.mood, level: job == .talk ? 0.6 : 0,
        gaze: job == .quick ? CGPoint(x: 0.7, y: 0.5) : CGPoint(x: 0, y: 0.25), width: 74
      ).offset(y: -2)
    }
    .frame(width: 70, height: 50).clipShape(NotchShape(radius: 17)).accessibilityHidden(true)
  }
}

struct ChangeStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 14, weight: .heavy))
      .padding(.horizontal, 17).frame(height: 38)
      .foregroundStyle(NotebookColor.ink)
      .background(NotebookColor.ice, in: Capsule()).contentShape(Capsule())
      .opacity(configuration.isPressed ? 0.65 : 1)
  }
}

private struct ExtraStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 12.5, weight: .heavy))
      .padding(.horizontal, 11).frame(height: 27)
      .overlay(
        Capsule().stroke(NotebookColor.quiet.opacity(0.5), style: StrokeStyle(lineWidth: 1.3, dash: [4, 3])))
      .contentShape(Capsule()).fixedSize()
      .opacity(configuration.isPressed ? 0.6 : 1)
  }
}

// MARK: - One job

private struct PickPage: View {
  @ObservedObject var room: BrainRoom
  @ObservedObject var settings: Preferences
  let job: Job

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Crumb(title: translated("Who does what")) { room.home() }
      BigTitle(text: job.question)
      HStack(alignment: .top, spacing: 24) {
        ScrollView {
          VStack(spacing: 7) {
            ForEach(room.choices(job), id: \.self) { helper in choice(helper) }
          }.padding(6)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: 264).padding(-6)
        panel
      }
      .padding(.top, 8)
      .frame(maxHeight: .infinity, alignment: .top)
    }
  }

  private func choice(_ helper: Helper?) -> some View {
    let on = helper == room.pick
    return Button { room.choose(helper) } label: {
      HStack(spacing: 12) {
        if let shown = helper ?? (job == .talk ? nil : settings.thinker) {
          LogoTile(helper: shown, size: 34)
        } else {
          JobFace(job: nil, width: 36).frame(width: 34)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text(room.title(helper, job)).font(.system(size: 14.5, weight: .heavy))
          Text(room.note(helper, job)).font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(NotebookColor.quiet)
        }.lineLimit(1).minimumScaleFactor(0.85)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12).frame(height: 57)
    }
    .buttonStyle(TileStyle())
    .ringed(on)
    .accessibilityLabel(room.title(helper, job) + ", " + room.note(helper, job))
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private var panel: some View {
    VStack(alignment: .leading, spacing: 0) {
      if deaf {
        DeafOllama(room: room)
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 0) {
            top
            Said(sentence, size: 14.5).padding(.top, 14)
            details
          }
          .padding(.horizontal, 20).padding(.bottom, 14)
        }.scrollBounceBehavior(.basedOnSize)
      }
      Spacer(minLength: 0)
      foot.padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 20)
    }
    .frame(maxWidth: .infinity, maxHeight: 506, alignment: .topLeading)
    .background(NotebookColor.soft, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
  }

  /// Ollama is there, but none of its models can listen.
  private var deaf: Bool {
    guard job == .listen, room.pick == .local else { return false }
    if room.model(job, .local) != nil { return false }
    return !room.shelf.isLoading(.speech, .local)
  }

  private var name: String { room.title(room.pick, job) }
  private var missing: Provider? {
    guard let provider = room.pick?.provider, !settings.connected.contains(provider) else { return nil }
    return provider
  }

  // MARK: The picture on top

  @ViewBuilder private var top: some View {
    if job == .quick {
      ButtonsPicture().padding(.top, 20)
    } else {
      Stage(room: room, job: job, words: stageWords, quiet: missing != nil || waiting != nil)
      if job != .think, let helper = room.pick {
        VoiceWay(helper: helper).padding(.top, job == .listen && room.canTry ? 34 : 18)
      }
    }
  }
  private var waiting: String? {
    if case .wait(let text) = room.press(job) { return text }
    return nil
  }
  private var stageWords: String {
    if let missing {
      switch job {
      case .listen: return translated("Add a key, and try me here.")
      case .talk: return translated("Add a key, and I can talk.")
      default: return translated("Add your \(missing.name) key, and I can think.")
      }
    }
    switch job {
    case .listen:
      if room.pick == .mac, !room.canTry { return translated("This Mac can’t follow your language.") }
      switch room.ears.phase {
      case .quiet: return translated("Say something.")
      case .listening: return translated("I’m listening.")
      case .heard(let words): return translated("“\(words)”")
      case .failed(let why): return why
      }
    case .talk:
      return room.pick == nil
        ? translated("I’ll keep my answers in writing.") : translated("I’ll say it out loud.")
    default:
      if room.pick == .chatGPT {
        return room.chatGPT.state == .ready && room.chatGPT.problem == nil
          ? waiting ?? translated("What shall we do?") : room.chatGPT.words
      }
      guard room.pick == .plan else { return waiting ?? translated("What shall we do?") }
      switch room.plan.state {
      case .ready: return translated("What shall we do?")
      default: return room.plan.state.line()
      }
    }
  }

  // MARK: Who gets what

  private var sentence: String {
    let brain = settings.thinker?.name ?? translated("Your brain")
    switch job {
    case .think:
      switch room.pick {
      case .local:
        // Somebody else can still listen or find the buttons, and then it isn't everything.
        var others = [String]()
        if let quick = settings.quickHelper, !quick.free {
          others.append(
            settings.usesVisualDecision
              ? translated("**\(quick.name)** still makes the quick decisions, and can see the window too.")
              : translated("**\(quick.name)** still makes the quick decisions."))
        }
        if let talker = room.talker {
          others.append(translated("**\(talker.name)** still hears you and says my answers."))
        } else if !settings.ears.free {
          others.append(translated("**\(settings.ears.name)** still hears you."))
        }
        return others.isEmpty
          ? translated("Everything **stays on this Mac**.")
          : translated("What Ollama gets **stays on this Mac**.") + " " + others.joined(separator: " ")
      case .mac, nil: return ""
      case .plan, .chatGPT, .company:
        let brain = room.pick!.name
        let sees = settings.seesScreen && chosen?.support != .text && (settings.mode != .native || settings.isUniversalLive)
        // The conversation goes on with whoever thinks next, unless it was only on this Mac.
        let along = settings.brain != nil && settings.brain != room.pick && !settings.isLocalTask
          ? " " + translated("What we said in the last 15 minutes comes along.") : ""
        guard !sees else {
          return
            (passesOn
            ? translated(
              "What you ask, the app’s name, what its buttons, links and fields are called, and pictures of your screen go to **\(brain)**, and on to a company that runs the model.")
            : translated(
              "What you ask, the app’s name, what its buttons, links and fields are called, and pictures of your screen go to **\(brain)**."))
            + along
        }
        return (passesOn
          ? translated(
            "What you ask, the app’s name, and what its buttons, links and fields are called go to **\(brain)**, and on to a company that runs the model. Pictures of your screen only go when you say so.")
          : translated(
            "What you ask, the app’s name, and what its buttons, links and fields are called go to **\(brain)**. Pictures of your screen only go when you say so.")) + along
      }
    case .listen:
      switch room.pick {
      case .mac, .local: return translated("Your voice **stays on this Mac**.")
      case nil: return ""
      default:
        if room.current(.listen) == room.pick, LiveModel(room.pick) != nil, room.line(.talk).helper != nil {
          return translated("While we talk, **\(name)** hears you and speaks for me.")
        }
        // The one who listens can also be the one who thinks. Then nobody else gets the words.
        let words = room.pick == settings.brain || settings.brain == nil
          ? "" : " " + translated("\(brain) only gets the words.")
        return
          (passesOn
          ? translated("Your voice goes to **\(name)**, and on to a company that runs the model.")
          : translated("Your voice goes to **\(name)**.")) + words
      }
    case .quick:
      guard let pick = room.pick else { return translated("**\(brain)** thinks and finds the button.") }
      switch pick {
      case .local:
        return translated(
          "Ollama gets what you asked for and what the buttons are called. It **stays on this Mac**.")
      default:
        let sees =
          pick.provider.flatMap { QuickRoute(rawValue: $0.id) }.map {
            DecisionGuidance.acceptsImages($0, model: room.model(job, pick)?.id ?? "clef")
          } ?? false
        // Clef is a model. The words go to whoever runs it.
        return
          (passesOn
          ? translated(
            "**\(pick.name)**, and on to a company that runs the model, gets what you asked for, the app’s name, and what and where the buttons are.")
          : translated(
            "**\(pick.name)** gets what you asked for, the app’s name, and what and where the buttons are."))
          + (sees ? " " + translated("When I can see your screen, it sees the window too.") : "") + " "
          + (pick == .plan
            ? translated("It uses a little of your plan each time.")
            : translated("Adds a small cost to each request."))
      }
    case .talk:
      guard room.pick != nil else { return translated("You talk or type, and I write back.") }
      return translated("While we talk, **\(name)** hears you and speaks for me. It costs more than writing.")
    }
  }

  /// OpenRouter doesn't do the work itself, and it chooses who does.
  private var passesOn: Bool { room.pick == .company(.openRouter) }

  // MARK: The model, and how it works

  @ViewBuilder private var details: some View {
    if missing == nil, room.pick != .chatGPT || room.chatGPT.state.usable {
      if job.role != nil, room.pick != nil, room.pick != .mac, !talkingInstead { modelRow }
      // At a limit the big button leads there.
      if room.pick == .chatGPT, room.press(job) != .usage {
        PanelRow {
          Text(room.isNow(job) ? "Using ChatGPT plan" : "With your ChatGPT plan")
            .font(.system(size: 14.5, weight: .heavy))
          Spacer(minLength: 8)
          Button("Manage usage") { room.openUsage() }.buttonStyle(LinkStyle())
        }
      }
      if job == .think, room.press(.think) == .done, room.pick == settings.brain, !settings.nativePreset {
        ThinkingRows(settings: settings, options: settings.taskOptions)
      }
      if job == .think, chosen?.support == .text {
        Said(translated("This one can’t look at pictures, so I won’t see your screen."), size: 13)
          .foregroundStyle(NotebookColor.quiet).padding(.top, 10)
      }
      if job == .talk, let live = LiveModel(room.pick) { talkRows(live) }
      if job == .think, talkingInstead {
        PanelRow {
          Text("It thinks with a model of its own.").font(.system(size: 13, weight: .medium))
            .foregroundStyle(NotebookColor.quiet)
          Spacer(minLength: 8)
          Button("Pick one yourself") { room.openModels(job) }.buttonStyle(LinkStyle())
        }
      }
      if job == .listen, talkingInstead {
        Said(translated("Pick somebody else here, and I go back to writing my answers."), size: 13)
          .foregroundStyle(NotebookColor.quiet).padding(.top, 10)
      }
    }
  }
  private var chosen: CatalogEntry? { room.model(job, room.pick) }
  /// A company talks out loud, so it listens as well and no other model does.
  private var talkingInstead: Bool {
    let live = settings.mode == .native && !settings.isUniversalLive
    return live && (job == .listen || settings.nativePreset) && room.isNow(job)
  }

  @ViewBuilder private var modelRow: some View {
    if let entry = chosen {
      let shown = ModelName(entry)
      PanelRow {
        VStack(alignment: .leading, spacing: 2) {
          Text(room.origin(job)).font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(NotebookColor.quiet)
          Text(shown.title).font(.system(size: 14.5, weight: .heavy)).lineLimit(1)
            .truncationMode(.middle).help(entry.id)
        }
        Spacer(minLength: 8)
        Button("Change model") { room.openModels(job) }.buttonStyle(LinkStyle())
      }
    } else if !room.rows(job).isEmpty || room.canType(job) {
      PanelRow {
        Text(room.rows(job).isEmpty ? "No list yet" : "\(room.rows(job).count) to pick from")
          .font(.system(size: 14.5, weight: .heavy))
        Spacer(minLength: 8)
        if room.rows(job).isEmpty {
          Button("Add one by name") { room.openName(job) }.buttonStyle(LinkStyle())
        }
      }
    }
  }

  @ViewBuilder private func talkRows(_ live: LiveModel) -> some View {
    PanelRow {
      VStack(alignment: .leading, spacing: 2) {
        Text("Voice").font(.system(size: 12.5, weight: .medium)).foregroundStyle(NotebookColor.quiet)
        Text(live.short).font(.system(size: 14.5, weight: .heavy)).help(live.title)
      }
      Spacer(minLength: 0)
    }
    if let brain = settings.brain {
      PanelRow {
        Text("Who thinks meanwhile").font(.system(size: 14, weight: .heavy))
        Spacer(minLength: 8)
        Picker("Who thinks meanwhile", selection: $room.ownBrain) {
          Text(brain.short).tag(true)
          Text(brain == room.pick ? live.short : name).tag(false)
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
      }
    }
    if !room.ownBrain || settings.brain == nil {
      Said(translated("Then \(name) thinks too, and doesn’t get what I remember about you."), size: 13)
        .foregroundStyle(NotebookColor.quiet).padding(.bottom, 8)
    }
    if live == .duplex, room.isNow(.talk) {
      PanelRow {
        Text("How long it thinks").font(.system(size: 14, weight: .heavy))
        Spacer(minLength: 8)
        Picker(
          "How long it thinks",
          selection: Binding(get: { settings.duplexEffort }, set: { settings.setDuplexEffort($0) })
        ) {
          ForEach(DuplexEffort.allCases, id: \.self) { Text($0.plain).tag($0) }
        }.labelsHidden().pickerStyle(.segmented).fixedSize()
          .accessibilityHint("Longer can be better, and slower. It can cost more.")
      }
    }
  }

  // MARK: The button

  @ViewBuilder private var foot: some View {
    let press = room.press(job)
    VStack(spacing: 8) {
      if job == .think || job == .quick, room.pick == .plan, [.stopped, .slow].contains(room.plan.state) {
        Button("Look again") { room.lookAgain(job) }.buttonStyle(LinkStyle())
      }
      if room.pick == .chatGPT, press != .again { chatGPTFoot }
      if case .fix(let provider) = press {
        Said(translated("**\(provider.name)** doesn’t take your key any more."), size: 13)
      } else if press == .again, room.pick != .plan,
        room.pick != .chatGPT || room.chatGPT.state == .ready
      {
        Said(
          room.rows(job).isEmpty && room.shelf.trouble(job.role ?? .task, room.pick ?? .mac) == nil
            ? translated("\(name) has nobody for this job right now.") : translated("I can’t reach \(name) right now."),
          size: 13)
      } else if press == .openOllama, !deaf {
        Said(
          room.shelf.trouble(job.role ?? .task, .local) == .noOllama
            ? translated("Ollama isn’t running. I’ll notice when it is.")
            : translated("Ollama has no model for this yet. I’ll notice when it does."), size: 13)
      } else if press == .again {
        Said(room.plan.state.line(), size: 13)
      }
      if let role = job.role, let pick = room.pick, let chosen {
        if room.gone(job), press == .models {
          Said(translated("Ollama doesn’t have this one any more."), size: 13)
        } else if press == .done || press == .use {
          if room.shelf.trouble(role, pick) == .offline {
            Said(translated("I can’t reach \(name) right now."), size: 13)
          } else if pick != .plan, pick != .mac, room.shelf.misses(chosen.id, role, pick) {
            Said(translated("This one isn’t in \(pick.name)’s list right now."), size: 13)
          }
        }
      }
      if press == .continueWithChatGPT {
        Button("Continue with ChatGPT") { room.go(job) }.buttonStyle(ChatGPTButton())
          .keyboardShortcut(.defaultAction)
      } else {
        Button(label(press)) { room.go(job) }
          .buttonStyle(BigButton(look: press == .done || press == .cancelSignIn ? .soft : .strong))
          .disabled(waiting != nil)
          .keyboardShortcut(.defaultAction)
      }
    }
    .multilineTextAlignment(.center)
  }
  @ViewBuilder private var chatGPTFoot: some View {
    switch room.chatGPT.state {
    case .signedOut where room.chatGPT.known, .noUse, .notEligible:
      Button("Use another account") { room.continueWithChatGPT(another: true) }.buttonStyle(LinkStyle())
    case .usedUp, .stopped, .slow, .offline:
      Button("Look again") { room.lookAgain(job) }.buttonStyle(LinkStyle())
    default: EmptyView()
    }
  }
  private func label(_ press: BrainRoom.Press) -> String {
    switch press {
    case .done: translated("Done")
    case .use:
      room.pick == nil
        ? job == .talk ? translated("Keep it in writing") : translated("Let \(name) do it")
        : room.current(job) == room.pick && job == .talk
          ? settings.liveTextOnly ? translated("Say it out loud") : translated("Change it")
        : room.pick == .mac ? translated("Use this Mac") : translated("Use \(name)")
    case .models: translated("Pick a model")
    case .again: translated("Try again")
    case .openOllama: translated("Open Ollama")
    case .signIn: translated("Open Claude Code sign-in")
    case .cancelSignIn: translated("Cancel")
    case .ownKey: translated("Use a key instead")
    case .continueWithChatGPT: translated("Continue with ChatGPT")
    case .usage: translated("Manage usage")
    case .key(let provider): translated("Add your \(provider.name) key")
    case .fix: translated("Fix the key")
    case .wait(let text): text
    }
  }
}

/// One line inside the panel, with a thin line above it.
private struct PanelRow<Content: View>: View {
  @ViewBuilder let content: () -> Content
  var body: some View {
    HStack(alignment: .center, spacing: 0, content: content)
      .frame(minHeight: 38).padding(.vertical, 8)
      .overlay(alignment: .top) { NotebookColor.edge.frame(height: 1) }
      .padding(.top, 10)
  }
}

/// The black stage with Saga's face, and what it says.
private struct Stage: View {
  @ObservedObject var room: BrainRoom
  let job: Job
  let words: String
  let quiet: Bool

  var body: some View {
    HStack(spacing: 6) {
      LiveFace(mood: mood, level: room.ears.level, width: 132)
      Text(words)
        .font(.system(size: words.count > 60 ? 14 : 17, weight: .heavy))
        .foregroundStyle(quiet ? Night.quiet : .white)
        .lineLimit(5).minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.updatesFrequently)
    }
    .padding(.horizontal, 14).padding(.bottom, tries ? 14 : 0)
    .frame(height: 156)
    .background(Night.black, in: NotchShape(radius: 28))
    .overlay(alignment: .bottom) {
      if tries {
        Button { room.tryIt() } label: {
          HStack(spacing: 8) {
            Image(systemName: room.ears.listening ? "stop.fill" : "mic").font(.system(size: 13, weight: .bold))
            Text(label)
          }
        }
        .buttonStyle(BigButton(wide: false))
        .background(NotebookColor.soft, in: Capsule().inset(by: -3))
        .offset(y: 21)
      }
    }
  }
  private var tries: Bool { job == .listen && room.canTry }
  private var label: String {
    switch room.ears.phase {
    case .quiet: translated("Try it")
    case .listening: translated("Stop")
    case .heard, .failed: translated("Try again")
    }
  }
  private var mood: NotchMotionState {
    if room.ears.listening { return .listening }
    if case .heard = room.ears.phase { return .confirm }
    if job == .think, case .wait = room.press(job) { return .thinking }
    return .idle
  }
}

/// A small window with the right button circled.
private struct ButtonsPicture: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 6) {
        ForEach([0xF2675B, 0xF5BD4F, 0x5EC454], id: \.self) { hex in
          Circle().fill(
            Color(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
              blue: Double(hex & 255) / 255)
          ).frame(width: 9, height: 9)
        }
      }
      Text("Mia turns seven").font(.system(size: 17, weight: .heavy)).padding(.top, 20)
      HStack(spacing: 16) {
        let right = translated("Share")
        ForEach([translated("Print"), right, translated("Done")], id: \.self) { word in
          let label = Text(word).font(.system(size: 13, weight: .heavy))
            .padding(.horizontal, 13).frame(height: 30)
            .background(NotebookColor.ice, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
          if word == right { label.looped() } else { label }
        }
      }.padding(.top, 16)
    }
    .padding(16).frame(maxWidth: .infinity, alignment: .leading)
    .background(NotebookColor.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(NotebookColor.edge, lineWidth: 1.5))
    .accessibilityHidden(true)
  }
}

/// Ollama marks a model that can listen with one word. The pen circles it.
private struct DeafOllama: View {
  @ObservedObject var room: BrainRoom
  private var asleep: Bool { room.shelf.trouble(.speech, .local) == .noOllama }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      VStack(alignment: .leading, spacing: 12) {
        Text(verbatim: "gemma4:e4b").font(.system(size: 17, weight: .heavy))
        HStack(spacing: 14) {
          ForEach(["vision", "tools", "audio"], id: \.self) { word in
            let tag = Text(word).font(.system(size: 13, weight: .bold))
              .padding(.horizontal, 11).frame(height: 27)
              .background(NotebookColor.ice, in: Capsule())
            if word == "audio" { tag.looped() } else { tag }
          }
        }
      }
      .padding(18).frame(maxWidth: .infinity, alignment: .leading)
      .background(NotebookColor.sheet, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
      .accessibilityHidden(true)
      if asleep {
        Said(translated("Ollama isn’t running on this Mac. I’ll notice when it is."), size: 14.5)
      } else {
        Said(translated("None of your Ollama models can hear yet. Get one marked **audio**."), size: 14.5)
        Said(translated("I’ll notice when it’s there."), size: 14.5).foregroundStyle(NotebookColor.quiet)
      }
    }.padding(20)
  }
}

/// How long the brain thinks, and whether it may be quicker for more money.
struct ThinkingRows: View {
  let settings: Preferences
  let options: TaskModelOptions
  /// Only a company charges for thinking.
  private func room(for options: TaskModelOptions) -> String {
    if options.plan { return translated("Longer can be better, slower, and uses more of your plan.") }
    return settings.isLocalTask || settings.isClaudeTask
      ? translated("Longer can be better, and slower.")
      : translated("Longer can be better, slower and cost more.")
  }

  var body: some View {
    if !options.efforts.isEmpty {
      PanelRow {
        VStack(alignment: .leading, spacing: 2) {
          Text("How long it thinks").font(.system(size: 14, weight: .heavy))
          Text(
            options.efforts.contains(.off)
              ? room(for: options) : translated("This one always thinks a little.")
          ).font(.system(size: 12.5, weight: .medium)).foregroundStyle(NotebookColor.quiet)
        }
        Spacer(minLength: 8)
        Picker(
          "How long it thinks",
          selection: Binding(
            get: { options.effort }, set: { settings.setTaskOptions(options, effort: $0) })
        ) {
          ForEach([ThinkingEffort.automatic] + options.efforts, id: \.self) {
            Text(options.plainTitle($0)).tag($0)
          }
        }.labelsHidden().fixedSize()
      }
    }
    if let rate = options.fastRate {
      PanelRow {
        VStack(alignment: .leading, spacing: 2) {
          Text("Answer faster").font(.system(size: 14, weight: .heavy))
          Text(rate.plain).font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(NotebookColor.quiet).fixedSize(horizontal: false, vertical: true)
        }.help(rate.detail)
        Spacer(minLength: 8)
        BlueSwitch(
          title: translated("Answer faster"),
          on: Binding(get: { options.fast }, set: { settings.setTaskOptions(options, fast: $0) }))
      }
    }
  }
}

extension TaskModelOptions {
  func plainTitle(_ level: ThinkingEffort) -> String {
    effortTitle(level) == "On" ? translated("Yes") : level.plain
  }
}
extension ThinkingEffort {
  var plain: String {
    switch self {
    case .automatic: translated("It decides")
    case .off: translated("Not at all")
    case .minimal: translated("Very little")
    case .low: translated("A little")
    case .medium: translated("Some")
    case .high: translated("A lot")
    case .xhigh: translated("Even more")
    case .max: translated("The most")
    }
  }
}
extension DuplexEffort {
  var plain: String {
    switch self {
    case .low: translated("A little")
    case .medium: translated("Some")
    case .high: translated("A lot")
    }
  }
}
extension FastRate {
  /// What it costs, without the word nobody uses.
  var plain: String {
    switch self {
    case .double: translated("Costs twice as much")
    case .twoAndHalf: translated("Costs two and a half times as much")
    case .legacy: translated("Costs more. Ask the company how much")
    case .routed: translated("Can cost more. The price depends on who answers")
    case .preview: translated("Costs twice as much, and only some accounts can")
    }
  }
}
