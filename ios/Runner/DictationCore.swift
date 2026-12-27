import Foundation

/// The Foundation-only half of dictation (docs/ai-assistant.md § Dictation),
/// tested in native_tests/apple: which language to listen in, where the two
/// permissions stand together, and how loud a buffer is.
enum DictationCore {
  enum Access: String {
    case notAsked, granted, denied, restricted, unavailable
  }

  /// Speech recognition and the microphone are asked for separately, and
  /// dictation needs both: a refusal of either is a refusal, and one still to
  /// ask is asked.
  static func access(speech: Access, microphone: Access) -> Access {
    let both = [speech, microphone]
    for worst in [Access.unavailable, .restricted, .denied, .notAsked] where both.contains(worst) {
      return worst
    }
    return .granted
  }

  /// The one of [supported] to listen in: the app's language as the device
  /// has it (English is en-AU for an Australian), then that language as it is
  /// most spoken, then the device's own languages. Identifiers as Apple gives
  /// them, "de-DE" or "de_DE"; nil when none will do.
  static func locale(wanted: String, preferred: [String], supported: [String]) -> String? {
    let sorted = supported.sorted()
    func exact(_ id: String) -> String? { sorted.first { key($0) == key(id) } }
    func speaking(_ id: String) -> String? {
      let tag = parts(id)
      let same = sorted.filter { parts($0).language == tag.language }
      // Traditional and Simplified Chinese are not each other's stand-in.
      let script = same.filter { tag.script == nil || parts($0).script == tag.script }
      let of = script.isEmpty ? same : script
      return of.first { key($0) == key(home[tag.language] ?? "\(tag.language)-\(tag.language)") }
        ?? of.first
    }
    let language = parts(wanted).language
    let own = preferred.filter { parts($0).language == language }
    // A region the app names (pt_BR, fr_CA) is what the user picked.
    if parts(wanted).region != nil, let hit = exact(wanted) { return hit }
    if parts(wanted).region == nil {
      for id in own { if let hit = exact(id) { return hit } }
    }
    if let hit = exact(wanted) ?? speaking(wanted) { return hit }
    for id in preferred { if let hit = exact(id) ?? speaking(id) { return hit } }
    return nil
  }

  /// Where a language is most spoken, when its region isn't its own code.
  private static let home = [
    "en": "en-US", "ar": "ar-SA", "zh": "zh-CN", "pt": "pt-PT", "es": "es-ES", "ja": "ja-JP",
    "ko": "ko-KR", "sv": "sv-SE", "da": "da-DK", "cs": "cs-CZ", "el": "el-GR", "he": "he-IL",
    "uk": "uk-UA", "vi": "vi-VN", "nb": "nb-NO", "ca": "ca-ES", "ms": "ms-MY", "hi": "hi-IN",
  ]

  private static func parts(_ id: String) -> (language: String, script: String?, region: String?) {
    let bits = id.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
    var language = (bits.first ?? "").lowercased()
    if language == "no" { language = "nb" }
    var script = bits.dropFirst().first { $0.count == 4 }?.capitalized
    let region = bits.dropFirst().first { $0.count == 2 || $0.count == 3 }?.uppercased()
    if language == "zh", script == nil, let region {
      script = ["TW", "HK", "MO"].contains(region) ? "Hant" : "Hans"
    }
    return (language, script, region)
  }

  /// The same place written either way: zh-Hans-CN is zh-CN.
  private static func key(_ id: String) -> String {
    let p = parts(id)
    return [p.language, p.script ?? "", p.region ?? ""].joined(separator: "-")
  }

  /// How loud [rms] (0 to 1) is, for the bars: speech is about -50 to -10 dB.
  static func level(rms: Float) -> Double {
    guard rms.isFinite, rms > 0 else { return 0 }
    return min(1, max(0, (20 * log10(Double(rms)) + 50) / 40))
  }

  static func rms(_ samples: UnsafeBufferPointer<Float>) -> Float {
    if samples.isEmpty { return 0 }
    var sum: Float = 0
    for s in samples { sum += s * s }
    return (sum / Float(samples.count)).squareRoot()
  }

  /// Why the recognizer stopped, in the channel's words. [heard]: words came
  /// first, so it is only the end of them.
  static func ending(domain: String, code: Int, heard: Bool) -> String {
    // "Siri and Dictation are disabled": the system's own switch.
    if domain == "kLSRErrorDomain", code == 201 { return "off" }
    if heard { return "done" }
    // "No speech detected", and the older "Retry" said of the same silence.
    if domain == "kAFAssistantErrorDomain", [203, 1110].contains(code) { return "nothing" }
    return "failed"
  }
}
