import AppKit
import SwiftUI

// A manual check has no bridge to the operator. Even a provider response
// containing a perfectly formed command can never cause a desktop action.
@MainActor enum ModelCheck {
  /// A picture was refused by a model nobody knows about. One small picture and one small question
  /// tell whether it can't look at all, or only didn't like that picture.
  static func cannotLook(
    _ settings: Preferences, revision: Int, via network: Transport
  ) async -> Bool {
    guard settings.revision == revision, settings.imageSupport == .unknown, settings.isReady,
      !settings.nativePreset, !settings.isClaudeTask, !settings.isChatGPTTask,
      let picture = plainPicture
    else { return false }
    func question(_ image: String?) throws -> URLRequest {
      let system = "Return only a JSON object with the key ok and the boolean value true."
      return settings.isLocalTask
        ? try LocalOllama.plan(
          model: settings.localTaskModel, system: system, data: "Check this model connection.",
          image: image, outputLimit: 256, think: false, jsonMode: false)
        : try ProviderAPI(settings.active, settings.credential(for: settings.active)).plan(
          model: settings.model, system: system, data: "Check this model connection.", image: image,
          outputLimit: 256, options: settings.taskOptions, jsonMode: false)
    }
    // Both are made now, so a change of settings can't send the second one somewhere else.
    guard let look = try? question(picture), let read = try? question(nil) else { return false }
    do {
      _ = try await network.send(look, hasImage: true)
      return false
    } catch Stop.incompatible {
      guard !Task.isCancelled, settings.revision == revision else { return false }
      return (try? await network.send(read, hasImage: false)) != nil && !Task.isCancelled
        && settings.revision == revision
    } catch { return false }
  }
  /// One grey square, made here.
  private static var plainPicture: String? {
    let square = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 3,
      hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
    guard let square, let bytes = square.bitmapData else { return nil }
    memset(bytes, 128, square.bytesPerRow * square.pixelsHigh)
    return square.representation(using: .jpeg, properties: [:])?.base64EncodedString()
  }

  @discardableResult
  static func verify(
    _ role: ModelRole, settings: Preferences, via network: Transport,
    claude: ClaudeCode.Maker = ClaudeCode.make, chatGPT: ChatGPTBrain.Maker = ChatGPTBrain.make
  ) async throws -> ReportedSpeed? {
    let revision = settings.revision
    var speed: ReportedSpeed?
    try Task.checkCancellation()
    switch role {
    case .speech: throw Stop.unsupported
    case .decision:
      let options = [
        ["key": "c0", "description": "Calendar"], ["key": "c1", "description": "Library"],
      ]
      if settings.isClaudeDecision {
        let helper = claude(settings.claudeDecisionModel, false)
        defer { helper.close() }
        let ask = try ClaudeChoice.decide(target: "Library", options: options, review: false)
        let result = try await helper.ask(
          system: ask.system, data: ask.data, image: nil, effort: .low,
          allowed: { guard revision == settings.revision else { throw Stop.cancelled } })
        guard
          ClaudeChoice.scored(result, target: "Library", options: options, review: false)?.key
            == "c1"
        else { throw Stop.model }
      } else if settings.isLocalDecision {
        let request = try LocalOllama.decide(
          model: settings.localDecisionModel, target: "Library", options: options)
        let result = try await network.send(request, hasImage: false)
        guard LocalOllama.choice(result, target: "Library", options: options) == "c1" else {
          throw Stop.model
        }
      } else {
        guard let provider = settings.quick.provider else { throw Stop.notConfigured }
        let api = try ProviderAPI(provider, settings.credential(for: provider))
        let request = try api.decide(
          model: settings.decisionModel, target: "Library", options: options)
        let result = try await network.send(request, hasImage: false)
        guard ProviderAPI.choice(result, target: "Library", options: options) == "c1" else {
          throw Stop.model
        }
      }
    case .task:
      guard settings.isReady else { throw Stop.notConfigured }
      let message: String
      if settings.isClaudeTask {
        let planner = claude(settings.claudeModel, false)
        defer { planner.close() }
        message = try ProviderAPI.planReply(
          try await planner.ask(
            system: "Return only a JSON object with the key ok and the boolean value true.",
            data: "Check this model connection.", image: nil, effort: .low,
            allowed: { guard revision == settings.revision else { throw Stop.cancelled } }))
      } else if settings.isChatGPTTask {
        let planner = chatGPT()
        defer { planner.close() }
        message = try await planner.reply(
          model: settings.chatGPTModel,
          system: "Return only a JSON object with the key ok and the boolean value true.",
          data: "Check this model connection.", options: settings.taskOptions,
          allowed: { guard revision == settings.revision else { throw Stop.cancelled } })
      } else if settings.isLocalTask {
        let localThink = settings.taskOptions.effort == .low
        let request = try LocalOllama.plan(
          model: settings.localTaskModel,
          system: "Return only a JSON object with the key ok and the boolean value true.",
          data: "Check this model connection.", image: nil, outputLimit: 256,
          think: localThink, jsonMode: true)
        let result: Payload
        do {
          result = try await network.send(request, hasImage: false)
        } catch Stop.providerRejected {
          let fallback = try LocalOllama.plan(
            model: settings.localTaskModel,
            system: "Return only a JSON object with the key ok and the boolean value true.",
            data: "Check this model connection.", image: nil, outputLimit: 256,
            think: localThink, jsonMode: false)
          result = try await network.send(fallback, hasImage: false)
        }
        message = try LocalOllama.reply(result)
      } else {
        let options = settings.taskOptions
        let api = try ProviderAPI(settings.active, settings.credential(for: settings.active))
        let request = try api.plan(
          model: settings.model,
          system: "Return only a JSON object with the key ok and the boolean value true.",
          data: "Check this model connection.", image: nil, outputLimit: 256,
          options: options, jsonMode: true)
        let result: Payload
        do {
          result = try await network.send(request, hasImage: false)
        } catch Stop.providerRejected {
          let fallback = try api.plan(
            model: settings.model,
            system: "Return only a JSON object with the key ok and the boolean value true.",
            data: "Check this model connection.", image: nil, outputLimit: 256,
            options: options, jsonMode: false)
          result = try await network.send(fallback, hasImage: false)
        }
        if options.fast { speed = ReportedSpeed(options.provider, result) }
        message = try api.reply(result)
      }
      let cleaned = Brain.extractSingleJSONObject(message, requiredKey: "ok")
      guard let parsed = try? JSONSerialization.jsonObject(with: Data(cleaned.utf8)) as? Payload,
        parsed.count == 1, let value = parsed["ok"] as? NSNumber,
        CFGetTypeID(value) == CFBooleanGetTypeID(),
        value.boolValue
      else { throw Stop.model }
    }
    try Task.checkCancellation()
    guard revision == settings.revision else { throw Stop.cancelled }
    return speed
  }
}

/// Asks the people who do the work one small question each, to see whether they answer.
struct ChecksPage: View {
  @ObservedObject var room: BrainRoom
  @ObservedObject var settings: Preferences
  @State private var test: Task<Void, Never>?
  @State private var busy: ModelRole?
  @State private var reports = [ModelRole: Report]()
  @State private var generation = UUID()
  struct Report: Equatable {
    let good: Bool
    let text: String
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Crumb(title: translated("Who does what")) { room.home() }
      BigTitle(text: translated("Do they work?"))
      Said(
        translated(
          "I send a small made-up question, and sometimes once more when the first isn’t understood. Nothing from your screen, your voice or your notes goes along, and nothing on your Mac gets pressed.")
          + " "
          + ((settings.isClaudeTask || settings.isChatGPTTask)
            && (settings.isClaudeDecision || !settings.hasDecision)
            ? translated("It uses a little of your plan.") : translated("It can cost a tiny bit.")), size: 14
      ).foregroundStyle(NotebookColor.quiet).padding(.bottom, 12)
      row(.task, .think)
      if settings.hasDecision { row(.decision, .quick) }
      Said(translated("Try who listens under **Listens**, with “Try it”."), size: 13.5)
        .foregroundStyle(NotebookColor.quiet).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { NotebookColor.edge.frame(height: 1) }
    }
    .onDisappear { cancel() }
  }

  private func row(_ role: ModelRole, _ job: Job) -> some View {
    let line = room.line(job)
    let model = role == .task ? settings.taskID : settings.activeDecisionModel
    return HStack(spacing: 14) {
      JobFace(job: job)
      if let helper = line.helper { LogoTile(helper: helper, size: 34) }
      VStack(alignment: .leading, spacing: 3) {
        Text(line.name).font(.system(size: 15.5, weight: .heavy))
        if let report = reports[role] {
          HStack(alignment: .firstTextBaseline, spacing: 6) {
            if report.good { PenTick() } else { Sketch(kind: .loop, size: 14) }
            Said(report.text, size: 13)
          }
        } else {
          Text(model).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
            .foregroundStyle(NotebookColor.quiet).help(model)
        }
      }
      Spacer(minLength: 8)
      if busy == role {
        ProgressView().controlSize(.small)
        Button("Stop") { cancel() }.buttonStyle(ChangeStyle())
      } else {
        Button(reports[role] == nil ? "Ask" : "Ask again") { send(role) }.buttonStyle(ChangeStyle())
          .disabled(busy != nil).accessibilityLabel("Ask \(line.name), \(job.title)")
      }
    }
    .padding(.vertical, 16)
    .overlay(alignment: .top) { NotebookColor.edge.frame(height: 1) }
  }

  private func cancel() {
    generation = UUID()
    test?.cancel()
    test = nil
    busy = nil
  }
  private func send(_ role: ModelRole) {
    guard busy == nil else { return }
    busy = role
    reports[role] = nil
    let token = UUID()
    generation = token
    let (plan, chatGPT) = (room.plan, room.chatGPT)
    test = Task { @MainActor in
      let network = Network()
      defer { network.cancel() }
      let report: Report
      do {
        let speed = try await ModelCheck.verify(role, settings: settings, via: network)
        report = Report(good: true, text: Self.worked(role, speed))
      } catch {
        report = Report(
          good: false, text: Self.failed(role, error as? Stop ?? .network, settings, plan, chatGPT))
      }
      guard !Task.isCancelled, token == generation else { return }
      reports[role] = report
      busy = nil
      test = nil
    }
  }

  static func worked(_ role: ModelRole, _ speed: ReportedSpeed?) -> String {
    let answer = role == .decision ? translated("Found the right button.") : translated("Answered.")
    switch speed {
    case .fast: return answer + " " + translated("It was the faster way.")
    case .standard: return answer + " " + translated("At normal speed, although you asked for faster.")
    case .unknown: return answer + " " + translated("It didn’t say how fast it went.")
    case nil: return answer
    }
  }
  static func failed(
    _ role: ModelRole, _ reason: Stop, _ settings: Preferences, _ plan: ClaudePlan,
    _ chatGPT: ChatGPTPlan
  ) -> String {
    if role == .task, reason == .providerIncomplete,
      ![.automatic, .off].contains(settings.taskOptions.effort)
    {
      return translated("It ran out of room while thinking. Let it think less.")
    }
    if role == .task, reason == .providerRejected, settings.taskOptions.fast {
      return translated("The company said no. Try it with “Answer faster” off.")
    }
    if role == .task ? settings.isClaudeTask : settings.isClaudeDecision,
      let note = plan.note(for: reason)
    {
      return note
    }
    if role == .task, settings.isChatGPTTask, let note = chatGPT.note(for: reason) { return note }
    return reason == .model
      ? translated("It answered, but not in a way I can use. Pick another model.") : reason.explanation
  }
}
