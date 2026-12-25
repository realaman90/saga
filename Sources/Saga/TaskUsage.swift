import Foundation

struct StepCounts {
  var requested = 0
  var sent = 0
  var verified = 0
}

// Never retain a frame, a window name, a transcript or a framework error.
// The live stream and an image included in a task call are independent.
enum LiveViewStatus: String {
  case off = "It heard you, and saw nothing."
  case waiting = "It was still waiting for a window it may see."
  case sharing = "It saw your window."
  case access = "It stopped seeing your window, because this Mac didn’t allow it."
  case focus = "It stopped seeing your window, because you went to another one."
  case protected = "It stopped seeing your window, because something looked private."
  case timedOut = "It stopped seeing your window, because checking it took too long."
  case unavailable = "It stopped seeing your window, because there was no clear picture."

  static let kept: [String.LocalizationValue] = [
    "It heard you, and saw nothing.",
    "It was still waiting for a window it may see.",
    "It saw your window.",
    "It stopped seeing your window, because this Mac didn’t allow it.",
    "It stopped seeing your window, because you went to another one.",
    "It stopped seeing your window, because something looked private.",
    "It stopped seeing your window, because checking it took too long.",
    "It stopped seeing your window, because there was no clear picture.",
  ]

  static func paused(_ error: Error) -> Self {
    switch error as? Stop {
    case .screen, .control: return .access
    case .focus, .changed, .windowNotReady: return .focus
    case .sensitive: return .protected
    case .screenTimeout: return .timedOut
    default: return .unavailable
    }
  }
}

// Reduce a provider's response to a fixed value. The requested tier alone
// cannot tell us whether a provider actually used priority processing.
enum ReportedSpeed: String {
  case fast = "Fast confirmed"
  case standard = "Served at standard speed"
  case unknown = "Speed unconfirmed"

  init(_ provider: Provider, _ body: Payload) {
    switch provider {
    case .anthropic:
      switch (body["usage"] as? Payload)?["speed"] as? String {
      case "fast": self = .fast
      case "standard": self = .standard
      default: self = .unknown
      }
    case .openAI, .openRouter:
      switch body["service_tier"] as? String {
      case "fast", "priority": self = .fast
      case "default", "standard": self = .standard
      default: self = .unknown
      }
    default: self = .unknown
    }
  }
}

// In memory for this process only. Count submissions separately from
// decisions accepted by the policy. A submission does not prove a charge.
struct TaskUsage {
  let id: Int
  let provider: Provider
  let quick: QuickRoute
  let localTask: Bool
  let localDecision: Bool
  let claudeDecision: Bool
  let chatGPTTask: Bool

  init(
    id: Int, provider: Provider, quick: QuickRoute,
    localTask: Bool = false, localDecision: Bool = false, claudeDecision: Bool = false,
    chatGPTTask: Bool = false
  ) {
    self.id = id
    self.provider = provider
    self.quick = quick
    self.localTask = localTask
    self.localDecision = localDecision
    self.claudeDecision = claudeDecision
    self.chatGPTTask = chatGPTTask
  }
  private(set) var plannerCount = 0
  private(set) var fastRequests = 0
  private(set) var fastConfirmed = 0
  private(set) var standardConfirmed = 0
  private(set) var decisionCount = 0
  private(set) var guidedSteps = 0
  private(set) var decisionMaps = 0
  private(set) var decisionWindows = 0
  private(set) var controlFallbacks = 0
  private(set) var accepted = 0
  private(set) var suggestions = 0
  private(set) var frames = 0
  private(set) var liveModel: LiveModel?
  private(set) var delegated = false
  private(set) var livePlans = 0
  private(set) var viewStatus = LiveViewStatus.off
  private(set) var controlScans = 0
  private(set) var mostRecentButtons = 0
  private(set) var sawClear = false
  private(set) var scrolls = StepCounts()
  private(set) var buttons = StepCounts()
  private(set) var helperUnavailable = false
  enum JournalStatus: String {
    case completed = "I kept what worked, on this Mac"
    case stopped = "I kept why it stopped, on this Mac"
    case failed = "I couldn’t keep a note about it"

    static let kept: [String.LocalizationValue] = [
      "I kept what worked, on this Mac.", "I kept why it stopped, on this Mac.",
      "I couldn’t keep a note about it.",
    ]
  }
  var journal: JournalStatus?
  var compacted = 0
  enum MemoryStatus: String {
    case method = "I used a way that worked before"
    case used = "I used one thing I remember"
    case earlier = "I looked at what you asked before"
    case saved = "I remembered something new"
    case learned = "I learned from what you picked"
    case unavailable = "I couldn’t open my memory"
    case skipped = "I remembered nothing new"

    static let kept: [String.LocalizationValue] = [
      "I used a way that worked before.", "I used one thing I remember.",
      "I looked at what you asked before.", "I remembered something new.",
      "I learned from what you picked.", "I couldn’t open my memory.", "I remembered nothing new.",
    ]
  }
  var memory: MemoryStatus?
  enum Result: String {
    case verified, replied, limited
    case noAction = "no-action"
  }
  private(set) var result: Result?
  private(set) var failure: Stop?
  /// It stopped because a browser hadn't told yet if its window is private.
  private var browserUntold = false
  private(set) var hint: AccessHint?
  // Store only enum values and counters. Resolve human-readable copy locally
  // when displayed. Model IDs are editable strings and stay in Settings.
  var code: String? { failure?.rawValue ?? result?.rawValue }
  var outcome: String? {
    if let hint { return hint.message }
    if failure == .sensitive {
      return browserUntold ? PrivacyFilter.notToldYet : PrivacyFilter.privateInFront
    }
    if let failure { return failure.explanation }
    switch result {
    case .verified: return translated("Done, and I checked it.")
    case .noAction: return translated("Done. There was nothing to press.")
    case .replied: return translated("I answered on your screen.")
    case .limited: return translated("I stopped, and said why.")
    case nil: return nil
    }
  }

  mutating func finish(
    phase: String, steps: Int, failure: Stop?, hint: AccessHint?, scrolls: StepCounts = .init(),
    buttons: StepCounts = .init()
  ) {
    self.buttons = buttons
    self.scrolls = scrolls
    self.failure = failure
    browserUntold = failure == .sensitive && PrivacyFilter.couldNotTell
    self.hint = hint
    result = nil
    guard failure == nil else { return }
    switch phase {
    case "answered": result = .replied
    case "limited": result = .limited
    case "completed": result = steps > 0 ? .verified : .noAction
    default: break
    }
  }

  var requestCount: Int { plannerCount + decisionCount }
  mutating func live(_ model: LiveModel, client: Bool, view: LiveViewStatus) {
    liveModel = model
    delegated = !client
    viewStatus = view
  }
  mutating func requestedLivePlan() { livePlans += 1 }
  mutating func offeredButtons(_ buttons: [Payload]) {
    controlScans += 1
    mostRecentButtons = buttons.count
    sawClear = sawClear || buttons.contains { $0["effect"] as? String == "clear" }
  }
  mutating func submittedPlan(image: Bool, fast: Bool = false) {
    plannerCount += 1
    if image { frames += 1 }
    if fast { fastRequests += 1 }
  }
  mutating func receivedSpeed(_ speed: ReportedSpeed) {
    switch speed {
    case .fast: fastConfirmed += 1
    case .standard: standardConfirmed += 1
    case .unknown: break
    }
  }
  var fastSummary: String? {
    guard fastRequests > 0 else { return nil }
    let unknown = fastRequests - fastConfirmed - standardConfirmed
    var counts = ["\(fastConfirmed) Fast"]
    if standardConfirmed > 0 { counts.append("\(standardConfirmed) standard") }
    if unknown > 0 { counts.append("\(unknown) unconfirmed") }
    return "Fast requested · " + counts.joined(separator: ", ")
  }
  mutating func submittedDecision() { decisionCount += 1 }
  mutating func usedControlsOnly() { controlFallbacks += 1 }
  mutating func submittedAdvice(map: Bool, window: Bool) {
    submittedDecision()
    guidedSteps += 1
    if map { decisionMaps += 1 }
    if window { decisionWindows += 1 }
  }
  mutating func matched(review: Bool = false) {
    if review { suggestions += 1 } else { accepted += 1 }
  }
  mutating func unavailable() { helperUnavailable = true }
  var summary: String {
    if delegated {
      let model = liveModel == .openAI ? "GPT-6 Luna" : "Gemini Live"
      return model + " · " + (livePlans == 1 ? "1 planning step" : "\(livePlans) planning steps")
    }
    let decisions = decisionCount == 1 ? "1 quick call" : "\(decisionCount) quick calls"
    let tasks = plannerCount == 1 ? "1 task call" : "\(plannerCount) task calls"
    let totalImages = frames + decisionMaps + decisionWindows
    let images = totalImages == 1 ? "1 image" : "\(totalImages) images"
    return [decisions, tasks, images].joined(separator: "   ·   ")
  }
  /// What happened, for a person. Nothing here says what it cost.
  var detail: String {
    var lines = [String]()
    if let liveModel {
      let voice = liveModel == .openAI ? "GPT-Live" : "Gemini Live"
      lines.append(
        delegated
          ? translated("\(voice) talked and did the thinking.")
          : translated("\(voice) talked. Your own brain did the thinking."))
      lines.append(translated(kept: viewStatus.rawValue))
    }
    if controlScans > 0 {
      lines.append(
        Self.times(
          controlScans, translated("Looked for buttons once."), translated("Looked for buttons twice."),
          translated("Looked for buttons \(controlScans) times."))
          + " " + translated("The last time there were \(mostRecentButtons)."))
      if sawClear { lines.append(translated("One of those buttons would clear something.")) }
    }
    if scrolls.requested > 0 {
      lines.append(
        translated(
          "Scrolling: \(scrolls.requested) wanted, \(scrolls.sent) done, \(scrolls.verified) checked."))
    }
    if buttons.requested > 0 {
      lines.append(
        translated(
          "Buttons: \(buttons.requested) wanted, \(buttons.sent) done, \(buttons.verified) checked."))
    }
    if compacted > 0 {
      lines.append(
        compacted == 1
          ? translated("Shortened 1 earlier step.")
          : translated("Shortened \(compacted) earlier steps."))
    }
    if let memory { lines.append(translated(kept: memory.rawValue + ".")) }
    if let journal { lines.append(translated(kept: journal.rawValue + ".")) }
    if !delegated { lines.append(decisionDetail) }
    if guidedSteps > 0 {
      lines.append(guidedDetail)
      if decisionMaps > 0 {
        lines.append(
          Self.times(
            decisionMaps, translated("A drawing of where the buttons are went along once."),
            translated("A drawing of where the buttons are went along twice."),
            translated("A drawing of where the buttons are went along \(decisionMaps) times.")))
      }
    }
    if controlFallbacks > 0 {
      lines.append(
        Self.times(
          controlFallbacks, translated("Went on without a picture once."),
          translated("Went on without a picture twice."),
          translated("Went on without a picture \(controlFallbacks) times.")))
    }
    if plannerCount > 0, frames == 0 { lines.append(translated("Your brain got no pictures.")) }
    return lines.joined(separator: "\n")
  }
  private static func times(_ count: Int, _ once: String, _ twice: String, _ more: String) -> String {
    count == 1 ? once : count == 2 ? twice : more
  }
  private var guidedDetail: String {
    let steps = guidedSteps, pictures = decisionWindows
    guard pictures > 0 else {
      return Self.times(
        steps, translated("Help with the next step once."), translated("Help with the next step twice."),
        translated("Help with the next step \(steps) times."))
    }
    return Self.times(
      steps,
      Self.times(
        pictures, translated("Help with the next step once, with a picture of the window once."),
        translated("Help with the next step once, with a picture of the window twice."),
        translated("Help with the next step once, with a picture of the window \(pictures) times.")),
      Self.times(
        pictures, translated("Help with the next step twice, with a picture of the window once."),
        translated("Help with the next step twice, with a picture of the window twice."),
        translated("Help with the next step twice, with a picture of the window \(pictures) times.")),
      Self.times(
        pictures,
        translated("Help with the next step \(steps) times, with a picture of the window once."),
        translated("Help with the next step \(steps) times, with a picture of the window twice."),
        translated("Help with the next step \(steps) times, with a picture of the window \(pictures) times.")))
  }
  /// Pictures of the screen. The drawings of where buttons are show nothing of it, so they are apart.
  var pictures: Int { frames + decisionWindows }
  private var decisionDetail: String {
    if quick == .off && !localDecision && !claudeDecision {
      return translated("Your brain found the buttons itself.")
    }
    if helperUnavailable {
      return translated("Quick decisions didn’t answer, so your brain found the button.")
    }
    if decisionCount == 0 { return translated("There was nothing to decide quickly.") }
    return translated(
      "Quick decisions: \(accepted) used right away, \(suggestions) given to your brain as an idea.")
  }
  var fastDetail: String? {
    guard fastRequests > 0 else { return nil }
    let silent = fastRequests - fastConfirmed - standardConfirmed
    var said = [String]()
    said.append(
      Self.times(
        fastRequests, translated("Asked to go faster once."), translated("Asked to go faster twice."),
        translated("Asked to go faster \(fastRequests) times.")))
    if fastConfirmed > 0 {
      said.append(
        Self.times(
          fastConfirmed, translated("It did once."), translated("It did twice."),
          translated("It did \(fastConfirmed) times.")))
    }
    if standardConfirmed > 0 {
      said.append(
        Self.times(
          standardConfirmed, translated("Once it went at normal speed."),
          translated("Twice it went at normal speed."),
          translated("\(standardConfirmed) times it went at normal speed.")))
    }
    if silent > 0 {
      said.append(
        Self.times(
          silent, translated("Once it didn’t say."), translated("Twice it didn’t say."),
          translated("\(silent) times it didn’t say.")))
    }
    return said.joined(separator: " ")
  }
}
