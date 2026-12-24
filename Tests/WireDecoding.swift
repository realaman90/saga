import Foundation

extension NativeChecks {
  static func wireDecoding() throws {
    let token = "fixture-" + UUID().uuidString
    let api = try ProviderAPI(.openAI, Credential(token, for: .openAI))
    let raw = #"""
    {"status":"completed","error":null,"incomplete_details":null,
      "output":[{"type":"reasoning","summary":[]},{"type":"message","role":"assistant",
      "status":"completed","content":[{"type":"output_text","text":"{\"ok\":true}","annotations":[]}]}]}
    """#
    let response = try Network.decode(Data(raw.utf8))
    try require(try api.reply(response) == #"{"ok":true}"#)
    for invalid in [
      #"{"error":{"code":"bad"}}"#, #"{"error":false}"#, #"{"error":""}"#,
      #"{"error":null,"success":false}"#, #"{"success":0}"#, #"{"success":"true"}"#,
      #"{"success":1}"#, #"{"error":[]}"#, "[]", "null", "{",
    ] {
      precondition((try? Network.decode(Data(invalid.utf8))) == nil)
    }
    for bad in [
      raw.replacingOccurrences(of: "completed", with: "incomplete"),
      raw.replacingOccurrences(of: "reasoning", with: "function_call"),
      raw.replacingOccurrences(of: "output_text", with: "refusal"),
      raw.replacingOccurrences(of: "assistant", with: "user"),
    ] {
      let object = try Network.decode(Data(bad.utf8))
      precondition((try? api.reply(object)) == nil)
    }
    var error = response
    error["error"] = ["code": "invalid"]
    precondition((try? api.reply(error)) == nil)
    let decision = judgement("c0")
    for empty in [NSNull() as Any, [] as [Any]] {
      let text: Payload = [
        "role": "assistant", "content": "OK", "tool_calls": empty, "refusal": NSNull(),
      ]
      for provider in [Provider.openRouter, .ollama, .cloudflare] {
        let adapter = try ProviderAPI(provider, Credential(token, account: account, for: provider))
        func wrap(_ msg: Payload) -> Payload {
          if provider == .ollama { return ["done": true, "message": msg] }
          return ["choices": [["finish_reason": "stop", "message": msg] as Payload]]
        }
        try require(try adapter.reply(wrap(text)) == "OK")
        for (field, invalid) in [
          ("tool_calls", [["type": "function"]] as Any), ("tool_calls", "bad" as Any),
          ("refusal", "blocked" as Any), ("function_call", ["name": "external"] as Any),
        ] {
          var bad = text
          bad[field] = invalid
          precondition((try? adapter.reply(wrap(bad))) == nil)
        }
      }
    }
    var quick = decision
    quick["error"] = NSNull()
    precondition(ProviderAPI.choice(quick, target: "Garden", options: options) == "c0")
    quick["error"] = "denied"
    precondition(ProviderAPI.choice(quick, target: "Garden", options: options) == nil)
    print("JSON null errors, completed responses, genuine errors, refusals and tool requests passed.")
  }
}
