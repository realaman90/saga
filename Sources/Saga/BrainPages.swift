import SwiftUI

// The quieter Brain pages: the list of models, a name typed by hand, and the keys.

// MARK: - The list of models

struct ModelsPage: View {
  @ObservedObject var room: BrainRoom
  @ObservedObject var settings: Preferences
  let job: Job
  @State private var search = ""
  @State private var seesOnly = false
  @State private var fastOnly = false
  @State private var want: String?

  private var title: String {
    switch job {
    case .think: translated("Models that can think")
    case .listen: translated("Models that can listen")
    case .quick, .talk: translated("Models for quick decisions")
    }
  }
  private var name: String { room.title(room.pick, job) }
  private var rows: [CatalogEntry] { room.rows(job) }
  private var now: CatalogEntry? { room.model(job, room.pick) }
  private func rate(_ entry: CatalogEntry) -> FastRate? {
    guard job == .think, let provider = room.pick?.provider else { return nil }
    return TaskModelOptions.rate(provider, entry.id)
  }
  private var shown: [CatalogEntry] {
    Self.found(rows, search, first: now?.id) {
      (!seesOnly || $0.support == .images) && (!fastOnly || rate($0) != nil)
    }
  }
  static func found(
    _ rows: [CatalogEntry], _ search: String, first: String?,
    fits: (CatalogEntry) -> Bool = { _ in true }
  ) -> [CatalogEntry] {
    let words = search.lowercased().split(separator: " ")
    let hits = rows.filter { row in
      let text = (row.id + " " + (row.name ?? "")).lowercased()
      return fits(row) && words.allSatisfy { text.contains($0) }
    }
    return hits.filter { $0.id == first } + hits.filter { $0.id != first }
  }
  private var selected: CatalogEntry? {
    let id = want ?? now?.id
    return shown.first { $0.id == id }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Crumb(title: job.question) { room.back(to: job) }
      HStack {
        BigTitle(text: title)
        Spacer()
        if let pick = room.pick { LogoTile(helper: pick, size: 34) }
      }
      if room.pick != .plan {
        HStack(spacing: 12) {
          SearchField(text: $search)
          if job == .think, rows.contains(where: { $0.support == .images }) {
            Toggle("Can look at pictures", isOn: $seesOnly).toggleStyle(.checkbox)
          }
          if rows.contains(where: { rate($0) != nil }) {
            Toggle("Can go faster", isOn: $fastOnly).toggleStyle(.checkbox)
          }
          Button { room.lookAgain(job) } label: { Image(systemName: "arrow.clockwise") }
            .buttonStyle(DotStyle()).help("Look again").accessibilityLabel("Look again")
        }.font(.system(size: 13, weight: .medium)).padding(.top, 6)
      }
      list.padding(.top, 6)
      HStack {
        if room.canType(job) {
          Button("Not in the list? Add it by name") { room.openName(job) }.buttonStyle(LinkStyle())
        }
        Spacer()
        Button("Use this one") {
          if let selected { room.want(selected, for: job) }
        }.buttonStyle(BigButton(wide: false)).disabled(selected == nil)
          .keyboardShortcut(.defaultAction)
      }.padding(.top, 8)
    }
  }

  @ViewBuilder private var list: some View {
    if shown.isEmpty {
      VStack(spacing: 10) {
        Spacer()
        if room.pick.map({ room.shelf.isLoading(job.role ?? .task, $0) }) == true {
          ProgressView().controlSize(.small)
          Text("Looking…")
        } else if rows.isEmpty {
          switch room.pick.flatMap({ room.shelf.trouble(job.role ?? .task, $0) }) {
          case .noOllama:
            Text("Ollama isn’t running.")
            Button("Open Ollama") { room.openOllama() }.buttonStyle(PillStyle())
          case .key:
            Text("\(name) doesn’t take your key any more.")
            if let provider = room.pick?.provider {
              Button("Fix the key") { room.ask([provider], then: .look(job)) }.buttonStyle(PillStyle())
            }
          default:
            Text("I couldn’t get the list from \(name).")
            Button("Try again") { room.lookAgain(job) }.buttonStyle(PillStyle())
          }
        } else {
          Text(search.isEmpty ? "None of these can do that." : "Nothing here by that name.")
        }
        Spacer()
      }.font(.system(size: 14.5, weight: .medium)).foregroundStyle(NotebookColor.quiet)
        .frame(maxWidth: .infinity)
    } else {
      let lead = search.isEmpty && shown.first?.id == now?.id ? shown.first : nil
      FadingScroll {
        VStack(spacing: 7) {
          if let lead { tile(lead) }
          LazyVGrid(
            columns: [GridItem(.flexible(), spacing: 11), GridItem(.flexible())], spacing: 7
          ) {
            ForEach(shown.filter { $0.id != lead?.id }) { tile($0) }
          }
        }.padding(.horizontal, 12)
      }
      .padding(.horizontal, -12)
    }
  }

  private func tile(_ entry: CatalogEntry) -> some View {
    let label = ModelName(entry)
    let on = selected?.id == entry.id
    return Button { want = entry.id } label: {
      VStack(alignment: .leading, spacing: 2) {
        Text(label.title).font(.system(size: 14.5, weight: .heavy)).lineLimit(1)
          .truncationMode(.middle)
        let facts = facts(entry, label)
        if !facts.isEmpty {
          Text(facts).font(.system(size: 12.5, weight: .medium)).foregroundStyle(NotebookColor.quiet)
            .lineLimit(1)
        }
      }
      .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 53, alignment: .leading)
    }
    .buttonStyle(TileStyle(radius: 13)).ringed(on).help(entry.id)
    .accessibilityAddTraits(on ? .isSelected : [])
  }

  private func facts(_ entry: CatalogEntry, _ label: ModelName) -> String {
    var facts = [String]()
    if room.pick == .plan, let claude = ClaudeModel(rawValue: entry.id) { facts.append(claude.detail) }
    if let maker = label.maker { facts.append(maker) }
    if job == .think, entry.support == .text { facts.append(translated("can’t look at pictures")) }
    if let provider = room.pick?.provider, rate(entry) != nil {
      facts.append(
        settings.fastEnabled(provider, model: entry.id)
          ? translated("set to go faster") : translated("can go faster"))
    }
    if entry.id == now?.id { facts.append(room.origin(job).startingSmall) }
    guard let first = facts.first else { return "" }
    return ([first.prefix(1).uppercased() + first.dropFirst()] + facts.dropFirst()).joined(separator: ", ")
  }
}

struct SearchField: View {
  @Binding var text: String
  var body: some View {
    TextField("", text: $text, prompt: Text("Search").foregroundStyle(NotebookColor.quiet))
      .textFieldStyle(.plain)
      .font(.system(size: 14, weight: .medium))
      .padding(.horizontal, 16).frame(height: 40)
      .background(NotebookColor.sheet, in: Capsule())
      .pillLine()
      .accessibilityLabel("Search models")
  }
}

// MARK: - A name typed by hand

struct NamePage: View {
  @ObservedObject var room: BrainRoom
  let job: Job
  @State private var text = ""
  @State private var said: BrainRoom.Typed?
  @FocusState private var focused: Bool

  private var maker: Bool { room.pick == .company(.openRouter) }
  private var example: String {
    maker
      ? translated("maker/name")
      : room.pick == .company(.cloudflare) ? translated("@cf/maker/name") : translated("its-name")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Crumb(title: translated("All models")) { room.openModels(job) }
      BigTitle(text: translated("What’s it called?"))
      Text("For one so new that it isn’t in the list yet.")
        .font(.system(size: 14.5, weight: .medium)).foregroundStyle(NotebookColor.quiet)
      TextField("", text: $text, prompt: Text(example).foregroundStyle(NotebookColor.quiet))
        .textFieldStyle(.plain).focused($focused)
        .font(.system(size: 16, weight: .medium)).padding(.horizontal, 16).frame(height: 48)
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(NotebookColor.edge, lineWidth: 2))
        .padding(.top, 14).autocorrectionDisabled()
        .accessibilityLabel("Model name")
        .onChange(of: text) { said = nil }
      answer.padding(.top, 8)
      Button("Use it") { send() }.buttonStyle(BigButton(wide: false))
        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        .keyboardShortcut(.defaultAction).padding(.top, 8)
      if maker {
        NotebookColor.edge.frame(height: 1).padding(.top, 24).padding(.bottom, 14)
        Text("Copy it from its page:").font(.system(size: 14, weight: .medium))
          .foregroundStyle(NotebookColor.quiet)
        HStack(spacing: 20) {
          Text(verbatim: "openrouter.ai/").fontWeight(.medium)
          Text("maker/name").fontWeight(.heavy).looped()
        }.font(.system(size: 15)).padding(.leading, 16).padding(.trailing, 26).frame(height: 44)
          .background(NotebookColor.soft, in: RoundedRectangle(cornerRadius: 12))
          .accessibilityElement(children: .combine)
      }
    }
    .frame(maxWidth: 500, alignment: .leading)
    .onAppear { focused = true }
  }

  @ViewBuilder private var answer: some View {
    switch said {
    case .wrong:
      notice(
        room.pick == .company(.gemini)
          ? translated("I don’t know that one. Pick a Gemini from the list.")
          : translated("That doesn’t look like a model’s name."))
    case .cloud: notice(translated("That one doesn’t run on this Mac. Pick Ollama Cloud for it."))
    case .unknown(let near):
      VStack(alignment: .leading, spacing: 9) {
        notice(translated("\(room.title(room.pick, job)) has nothing by that name in its list."))
        HStack(spacing: 16) {
          if let near {
            Button("Did you mean \(near)?") {
              text = near
              send()
            }.buttonStyle(LinkStyle())
          }
          Button("Use it anyway") { send(anyway: true) }.buttonStyle(LinkStyle())
        }
      }
    default: EmptyView()
    }
  }
  private func notice(_ text: String) -> some View {
    HStack(spacing: 8) {
      Sketch(kind: .loop, size: 17)
      Said(text, size: 14)
    }
  }
  private func send(anyway: Bool = false) { said = room.typed(text, for: job, anyway: anyway) }
}

// MARK: - Keys

struct KeysPage: View {
  @ObservedObject var room: BrainRoom
  @ObservedObject var settings: Preferences

  private let order: [Provider] = [
    .openAI, .gemini, .anthropic, .openRouter, .ollama, .cloudflare, .soniox, .fish,
  ]

  private func use(_ provider: Provider) -> String {
    let helper = Helper.company(provider)
    guard settings.connected.contains(provider) else {
      return provider.speechOnly
        ? translated("Can listen")
        : provider == .anthropic ? translated("Can think") : Self.can(provider)
    }
    let busy = Job.allCases.filter { room.line($0).helper == helper }.map { $0.title.lowercased() }
    return busy.isEmpty ? translated("Saved, not in use") : Self.sentence(busy)
  }
  private static func can(_ provider: Provider) -> String {
    let listens = ModelSource.list(.speech).contains(.provider(provider)) && provider != .ollama
    let talks = LiveModel(.company(provider)) != nil
    switch (listens, provider.canDecide, talks) {
    case (true, true, true): return translated("Can think, listen, make quick decisions and talk")
    case (true, true, false): return translated("Can think, listen and make quick decisions")
    case (true, false, true): return translated("Can think, listen and talk")
    case (true, false, false): return translated("Can think and listen")
    case (false, true, true): return translated("Can think, make quick decisions and talk")
    case (false, true, false): return translated("Can think and make quick decisions")
    case (false, false, true): return translated("Can think and talk")
    case (false, false, false): return translated("Can think")
    }
  }
  private static func sentence(_ jobs: [String]) -> String {
    let text = jobs.formatted(.list(type: .and).locale(SagaLanguage.lists))
    return text.prefix(1).uppercased() + text.dropFirst()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Crumb(title: translated("Who does what")) { room.home() }
      BigTitle(text: translated("Your keys"))
      Said(
        translated(
          "They stay in the keychain on this Mac. Each one only goes to its own company, and that company charges for what you use. A chat plan doesn’t pay for a key."),
        size: 13.5
      ).foregroundStyle(NotebookColor.quiet).padding(.bottom, 4)
      FadingScroll {
        VStack(spacing: 0) {
          if settings.chatGPTPlans { ChatGPTRow(room: room, plan: room.chatGPT, settings: settings) }
          if settings.claudePlans {
            HStack(spacing: 13) {
              LogoTile(helper: .plan, size: 34)
              VStack(alignment: .leading, spacing: 2) {
                Text("Your Claude plan").font(.system(size: 14.5, weight: .heavy))
                Text(
                  settings.isClaudeTask
                    ? "In use. No key needed" : "Works through Claude Code on this Mac. No key needed"
                ).font(.system(size: 12.5, weight: .medium)).foregroundStyle(NotebookColor.quiet)
              }
              Spacer(minLength: 8)
              Button(settings.isClaudeTask ? "Change" : "Use your plan") {
                room.open(.think, at: .plan)
              }.buttonStyle(PillStyle())
            }
            .frame(height: 56)
            .overlay(alignment: .top) { NotebookColor.edge.frame(height: 1) }
          }
          ForEach(order) { provider in
            let saved = settings.connected.contains(provider)
            HStack(spacing: 13) {
              LogoTile(helper: .company(provider), size: 34)
              VStack(alignment: .leading, spacing: 2) {
                Text(provider.name).font(.system(size: 14.5, weight: .heavy))
                Text(use(provider)).font(.system(size: 12.5, weight: .medium))
                  .foregroundStyle(NotebookColor.quiet)
              }
              Spacer(minLength: 8)
              if saved {
                PenTick()
                Button("Replace") { room.replace(provider) }.buttonStyle(PillStyle())
                  .accessibilityLabel("Replace the \(provider.name) key")
                Button("Remove") { room.askToRemove(provider) }.buttonStyle(PillStyle())
                  .accessibilityLabel("Remove the \(provider.name) key")
              } else {
                Button("Add a key") { room.replace(provider) }.buttonStyle(PillStyle())
                  .accessibilityLabel("Add a \(provider.name) key")
              }
            }
            .frame(height: 56)
            .overlay(alignment: .top) { NotebookColor.edge.frame(height: 1) }
          }
        }
      }
    }
  }
}

/// The ChatGPT plan among the keys: who is signed in, and the way out.
private struct ChatGPTRow: View {
  @ObservedObject var room: BrainRoom
  @ObservedObject var plan: ChatGPTPlan
  @ObservedObject var settings: Preferences
  private var here: Bool { plan.state.usable || [.noUse, .notEligible].contains(plan.state) }
  private var detail: String {
    guard here else {
      return plan.found
        ? translated("Found on this Mac. No key needed")
        : translated("Works after you sign in once. No key needed")
    }
    guard let email = plan.email else {
      return settings.isChatGPTTask ? translated("In use") : translated("Not in use")
    }
    return settings.isChatGPTTask
      ? translated("In use, as \(email)") : translated("Not in use, as \(email)")
  }

  var body: some View {
    HStack(spacing: 13) {
      LogoTile(helper: .chatGPT, size: 34)
      VStack(alignment: .leading, spacing: 2) {
        Text("Your ChatGPT plan").font(.system(size: 14.5, weight: .heavy))
        Text(detail).font(.system(size: 12.5, weight: .medium)).foregroundStyle(NotebookColor.quiet)
          .lineLimit(1).truncationMode(.middle)
      }
      Spacer(minLength: 8)
      if here {
        PenTick()
        if !settings.isChatGPTTask {
          Button("Use your plan") { room.open(.think, at: .chatGPT) }.buttonStyle(PillStyle())
        }
        Button("Another account") { room.anotherChatGPT() }.buttonStyle(PillStyle())
        Button("Sign out") { room.askToLeaveChatGPT() }.buttonStyle(PillStyle())
          .accessibilityLabel("Sign out of ChatGPT")
      } else {
        Button("Use your plan") { room.open(.think, at: .chatGPT) }.buttonStyle(PillStyle())
          .accessibilityLabel("Use your ChatGPT plan")
      }
    }
    .frame(height: 56)
    .overlay(alignment: .top) { NotebookColor.edge.frame(height: 1) }
  }
}

// MARK: - The cards that ask one thing

/// Hangs from the top of the window, black like the notch, over a dimmed page.
struct HangingCard<Card: Equatable, Inside: View>: View {
  let card: Card?
  /// The second value is true in a low window, where a card leaves its face out.
  @ViewBuilder let inside: (Card, Bool) -> Inside
  @Still private var still

  var body: some View {
    GeometryReader { window in hanging(low: window.size.height < 590) }
      .allowsHitTesting(card != nil)
  }

  private func hanging(low: Bool) -> some View {
    ZStack(alignment: .top) {
      if let card {
        Color.black.opacity(0.42).contentShape(Rectangle()).onTapGesture {}
          .accessibilityHidden(true).transition(.opacity)
        inside(card, low)
        .padding(.horizontal, 34).padding(.top, low ? 18 : 26).padding(.bottom, low ? 16 : 30)
        .frame(width: 440)
        .foregroundStyle(.white)
        .background {
          NotchShape(radius: 34).fill(Night.black)
            .shadow(color: .black.opacity(0.35), radius: 26, y: 12)
        }
        .environment(\.colorScheme, .dark)
        .transition(still ? .identity : .move(edge: .top).combined(with: .opacity))
        .accessibilityAddTraits(.isModal)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .animation(still ? nil : .spring(duration: 0.38, bounce: 0.16), value: card)
  }
}

struct RoomCard: View {
  @ObservedObject var room: BrainRoom

  var body: some View {
    HangingCard(card: room.card) { card, low in
      switch card {
      case .key(let companies, _): KeyCard(room: room, companies: companies, low: low)
      case .hears(let provider, let model, let step):
        HearsCard(room: room, provider: provider, model: model, talks: ![.use(.listen), .listen].contains(step))
      case .silence(let live, _): SilenceCard(room: room, live: live)
      case .remove(let provider): RemoveCard(room: room, provider: provider)
      case .greet: GreetCard(room: room)
      case .leave: LeaveCard(room: room)
      }
    }
  }
}

struct CardTitle: View {
  let title: String
  let text: String
  var body: some View {
    VStack(spacing: 7) {
      Text(title).font(.system(size: 22, weight: .black)).tracking(-0.4)
        .accessibilityAddTraits(.isHeader)
      if !text.isEmpty { Said(text, size: 14).foregroundStyle(Night.quiet) }
    }
    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
  }
}

private struct KeyCard: View {
  @ObservedObject var room: BrainRoom
  let companies: [Provider]
  let low: Bool
  @State private var key = ""
  @State private var account = ""
  @FocusState private var focus: Field?
  private enum Field { case account, key }
  /// Nil while nobody said which of the two it is from.
  private var provider: Provider? { room.asked }

  var body: some View {
    VStack(spacing: 13) {
      // Its eyes are shut while a key is pasted.
      if !low { LiveFace(mood: .idle, hidden: true, width: 116) }
      CardTitle(
        title: companies.count > 1 ? translated("Paste one key") : translated("Paste your \(companies[0].name) key"),
        text: translated("I’m not looking. Then I’ll carry on."))
      if companies.count > 1 {
        HStack(spacing: 12) {
          ForEach(companies) { company in
            Button {
              if company != provider { key = "" }
              room.choose(company: company)
              focus = .key
            } label: {
              VStack(spacing: 8) {
                LogoTile(helper: .company(company), size: 46)
                Text(company.name).font(.system(size: 14, weight: .heavy))
              }.frame(maxWidth: .infinity).padding(.vertical, 13)
                .background(Night.field, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            }.buttonStyle(.plain).ringed(company == provider)
              .accessibilityAddTraits(company == provider ? .isSelected : [])
          }
        }.padding(.vertical, 4).disabled(room.checking)
      }
      if provider == .cloudflare {
        field(
          translated("Account ID"), account.isEmpty,
          TextField("", text: $account).focused($focus, equals: .account))
          .accessibilityLabel("Cloudflare account ID")
      }
      field(translated("Your key"), key.isEmpty, SecureField("", text: $key).focused($focus, equals: .key))
        .accessibilityLabel(provider.map { translated("\($0.name) key") } ?? translated("Your key"))
      if let problem = room.problem {
        Said(problem, size: 13.5).foregroundStyle(NotebookColor.sun).multilineTextAlignment(.center)
      }
      VStack(spacing: 9) {
        Button(room.checking ? "Checking…" : "Save", action: send)
          .buttonStyle(BigButton(look: .night)).disabled(room.checking)
          .keyboardShortcut(.defaultAction)
        Button("Not now") { room.putAway() }.buttonStyle(BigButton(look: .nightSoft))
          .keyboardShortcut(.cancelAction)
      }
      HStack(spacing: 20) {
        if room.refused {
          Button("Keep it anyway") { room.keepKey() }.buttonStyle(LinkStyle())
        }
        if let provider {
          Button("Where do I get one?") { room.openKeyPage(provider) }.buttonStyle(LinkStyle())
        }
      }.padding(.top, 2)
    }
    .onAppear { focus = provider == .cloudflare ? .account : .key }
    .onDisappear {
      key = ""
      account = ""
    }
    .onChange(of: account) { room.retype() }
    .onChange(of: key) { _, text in
      if !text.isEmpty { room.retype() }
      // The first letters often say whose key it is. Then nobody has to.
      if let company = Provider.whose(text), companies.count > 1 { room.choose(company: company) }
    }
  }
  private func field(_ hint: String, _ empty: Bool, _ field: some View) -> some View {
    field.textFieldStyle(.plain).font(.system(size: 15.5, weight: .medium))
      .multilineTextAlignment(.center)
      .frame(height: 46)
      .overlay {
        // A hint of the field itself moves to the left once it has a colour.
        if empty {
          Text(hint).font(.system(size: 15.5, weight: .medium)).foregroundStyle(Night.quiet)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .padding(.horizontal, 14)
      .background(Night.field, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(.white.opacity(0.22), lineWidth: 1.5))
  }
  private func send() {
    room.save(key, account: account)
    // Kept on the card only while it still has to be corrected.
    if room.problem == nil { key = "" }
  }
}

private struct HearsCard: View {
  @ObservedObject var room: BrainRoom
  let provider: Provider
  let model: String?
  let talks: Bool
  var body: some View {
    VStack(spacing: 15) {
      LiveFace(mood: .idle, gaze: CGPoint(x: 0, y: 1), width: 116)
      VoiceWay(helper: .company(provider), size: 40).padding(.horizontal, 44)
      CardTitle(
        title: translated("\(provider.name) will hear you"),
        text: (talks ? translated("Only while we talk.") : translated("Only while I listen."))
          + (model.map { " " + translated("It passes your voice on to a company that runs \($0).") } ?? "")
          + " " + translated("\(provider.name) can charge for it."))
      VStack(spacing: 9) {
        Button("That’s fine") { room.agree() }.buttonStyle(BigButton(look: .night))
          .keyboardShortcut(.defaultAction)
        Button("Not now") { room.putAway() }.buttonStyle(BigButton(look: .nightSoft))
          .keyboardShortcut(.cancelAction)
      }
    }
  }
}

private struct SilenceCard: View {
  @ObservedObject var room: BrainRoom
  let live: LiveModel
  var body: some View {
    VStack(spacing: 15) {
      if let book = Portrait.book { JobPicture(job: nil, book: book) }
      CardTitle(
        title: translated("Then I’ll stop talking out loud"),
        text: translated(
          "Only \(live.provider.name) can listen while it talks for me. I’ll write my answers again."))
      VStack(spacing: 9) {
        Button("Write them") { room.agree() }.buttonStyle(BigButton(look: .night))
          .keyboardShortcut(.defaultAction)
        Button("Keep talking") { room.putAway() }.buttonStyle(BigButton(look: .nightSoft))
          .keyboardShortcut(.cancelAction)
      }
    }
  }
}

private struct RemoveCard: View {
  @ObservedObject var room: BrainRoom
  let provider: Provider
  private var jobs: [String] {
    Job.allCases.filter { room.line($0).helper == .company(provider) }.map { $0.title.lowercased() }
  }
  var body: some View {
    VStack(spacing: 15) {
      LogoTile(helper: .company(provider), size: 54).padding(.top, 10)
      CardTitle(
        title: translated("Remove the \(provider.name) key?"),
        text: (jobs.isEmpty ? "" : translated("\(provider.name) then stops doing its jobs here.") + " ")
          + translated("Your \(provider.name) account stays as it is."))
      if let problem = room.problem {
        Said(problem, size: 13.5).foregroundStyle(NotebookColor.sun).multilineTextAlignment(.center)
      }
      VStack(spacing: 9) {
        Button("Remove it") { room.remove(provider) }.buttonStyle(BigButton(look: .night))
        Button("Keep it") { room.putAway() }.buttonStyle(BigButton(look: .nightSoft))
          .keyboardShortcut(.cancelAction)
      }
    }
  }
}

private struct GreetCard: View {
  @ObservedObject var room: BrainRoom
  var body: some View {
    VStack(spacing: 15) {
      LogoTile(helper: .chatGPT, size: 54).padding(.top, 10)
      CardTitle(
        title: translated("You’re using your ChatGPT plan"),
        text: translated(
          "When I think, it counts toward your plan. You can see and limit how much in ChatGPT’s settings."))
      VStack(spacing: 9) {
        Button("Got it") { room.putAway() }.buttonStyle(BigButton(look: .night))
          .keyboardShortcut(.defaultAction)
        Button("Manage usage") {
          room.putAway()
          room.openUsage()
        }.buttonStyle(BigButton(look: .nightSoft))
      }
    }
  }
}

private struct LeaveCard: View {
  @ObservedObject var room: BrainRoom
  var body: some View {
    VStack(spacing: 15) {
      LogoTile(helper: .chatGPT, size: 54).padding(.top, 10)
      CardTitle(
        title: translated("Sign out of ChatGPT?"),
        text: room.settings.brain == .chatGPT
          ? translated("Then nobody thinks for me, until you sign in again or pick another brain.")
          : translated("You can sign in again whenever you like."))
      if let problem = room.problem {
        Said(problem, size: 13.5).foregroundStyle(NotebookColor.sun).multilineTextAlignment(.center)
      }
      VStack(spacing: 9) {
        Button(room.checking ? "Signing out…" : "Sign out") { room.leaveChatGPT() }
          .buttonStyle(BigButton(look: .night)).disabled(room.checking)
        Button("Stay signed in") { room.putAway() }.buttonStyle(BigButton(look: .nightSoft))
          .keyboardShortcut(.cancelAction).disabled(room.checking)
      }
    }
  }
}

// MARK: - The last task

/// A page, not a window of its own: what happened stays hidden from a call when Settings is.
struct LastPage: View {
  @ObservedObject var room: BrainRoom
  @ObservedObject var settings: Preferences
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Crumb(title: translated("Who does what")) { room.home() }
      BigTitle(text: translated("The last task"))
      if let usage = settings.latest {
        FadingScroll { LastTaskView(usage: usage).frame(maxWidth: .infinity, alignment: .leading) }
      } else {
        Said(translated("Nothing yet since I started."), size: 14).foregroundStyle(NotebookColor.quiet)
      }
    }
  }
}

struct LastTaskView: View {
  let usage: TaskUsage

  private var thinker: String {
    usage.localTask ? translated("Ollama on this Mac") : usage.chatGPTTask ? "ChatGPT" : usage.provider.name
  }
  private var decider: String? {
    usage.localDecision
      ? translated("Ollama on this Mac") : usage.claudeDecision ? "Claude" : usage.quick.provider?.name
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if let outcome = usage.outcome { Said(outcome, size: 16) }
      HStack(alignment: .top, spacing: 10) {
        count(
          usage.delegated ? usage.livePlans : usage.plannerCount,
          translated("thinking"), usage.delegated ? usage.liveModel?.provider.name ?? thinker : thinker)
        count(usage.decisionCount, translated("quick decisions"), decider ?? "")
        count(usage.pictures, translated("pictures sent"), "")
      }.fixedSize(horizontal: false, vertical: true)
      Said(usage.detail + (usage.fastDetail.map { "\n" + $0 } ?? ""), size: 13)
        .foregroundStyle(NotebookColor.quiet)
      Said(
        translated("These are tries, without the listening. What they cost is on the company’s own page."),
        size: 12.5
      )
        .foregroundStyle(NotebookColor.quiet)
      if let code = usage.code {
        Text("Result: \(code)").font(.system(size: 11, design: .monospaced))
          .foregroundStyle(NotebookColor.quiet).textSelection(.enabled)
      }
    }
    .foregroundStyle(NotebookColor.ink)
    .frame(width: 480, alignment: .leading)
    .fixedSize(horizontal: false, vertical: true)
  }
  private func count(_ number: Int, _ what: String, _ who: String) -> some View {
    VStack(alignment: .leading, spacing: 1) {
      Text(String(number)).font(.system(size: 24, weight: .black).monospacedDigit())
      Text(what).font(.system(size: 12, weight: .heavy))
      if !who.isEmpty {
        Text(who).font(.system(size: 11.5, weight: .medium)).foregroundStyle(NotebookColor.quiet)
      }
    }
    .lineLimit(1).minimumScaleFactor(0.8)
    .padding(11).frame(maxWidth: .infinity, minHeight: 78, maxHeight: .infinity, alignment: .topLeading)
    .background(NotebookColor.soft, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    .accessibilityElement(children: .combine)
  }
}
