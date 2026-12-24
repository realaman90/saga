import Foundation

/// One microphone for one sentence. `Dictation` is the real one.
@MainActor protocol Listener: AnyObject {
  var meter: LevelMeter { get }
  func requestAccess(_ reply: @escaping @MainActor (String?) -> Void)
  func record(send: @escaping (String) -> Void, failed: @escaping (String) -> Void) throws
  func close()
}
extension Dictation: Listener {}

/// "Try it" in the voice picker: listens to one sentence with somebody who isn't chosen yet, and
/// shows the words. Nothing is done with them and nothing is kept.
@MainActor final class Ears: ObservableObject {
  enum Phase: Equatable {
    case quiet, listening
    case heard(String)
    case failed(String)
  }
  @Published private(set) var phase = Phase.quiet
  @Published private(set) var level: CGFloat = 0
  private let make: @MainActor (SpeechSelection?) -> Listener
  private let patience: Duration
  private var listener: Listener?
  private var clock: Task<Void, Never>?
  private var pulse: Timer?
  private var loud = false

  init(
    patience: Duration = .seconds(20),
    make: @escaping @MainActor (SpeechSelection?) -> Listener = { Dictation(trying: $0) }
  ) {
    self.patience = patience
    self.make = make
  }

  var listening: Bool { phase == .listening }

  /// Nil listens with the Mac itself.
  func start(_ who: SpeechSelection?) {
    stop()
    let mine = make(who)
    listener = mine
    loud = false
    phase = .listening
    clock = Task { [weak self, patience] in
      do { try await Task.sleep(for: patience) } catch { return }
      guard let self, self.listener === mine else { return }
      self.end(
        .failed(
          self.loud
            ? translated("That took too long. Try again.")
            : translated("I didn’t hear anything. Is your microphone on?")))
    }
    mine.requestAccess { [weak self] problem in
      guard let self, self.listener === mine else { return }
      if let problem { return self.end(.failed(problem)) }
      do {
        try mine.record(
          send: { [weak self] words in
            guard let self, self.listener === mine else { return }
            self.end(.heard(words))
          },
          failed: { [weak self] reason in
            guard let self, self.listener === mine else { return }
            self.end(.failed(reason))
          })
        self.follow(mine.meter)
      } catch {
        self.end(.failed(translated("The microphone didn’t start. Try again.")))
      }
    }
  }

  func stop() { end(.quiet) }

  private func end(_ next: Phase) {
    clock?.cancel()
    clock = nil
    pulse?.invalidate()
    pulse = nil
    let last = listener
    listener = nil
    last?.close()
    level = 0
    if phase != next { phase = next }
  }

  private func follow(_ meter: LevelMeter) {
    guard listener != nil else { return }
    pulse = Timer.scheduledTimer(withTimeInterval: 1 / 15, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.level = meter.read()
        if self.level > 0.15 { self.loud = true }
      }
    }
  }
}
