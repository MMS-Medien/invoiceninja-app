import XCTest

@testable import Dictation

/// Dictation's pure half (docs/ai-assistant.md § Dictation).
final class DictationCoreTests: XCTestCase {
  private let supported = [
    "en-US", "en-GB", "en-AU", "de-DE", "de-AT", "fr-FR", "fr-CA", "pt-BR", "pt-PT", "es-ES",
    "es-MX", "zh-CN", "zh-TW", "zh-HK", "nb-NO", "ar-SA", "ja-JP",
  ]

  private func pick(_ wanted: String, _ preferred: [String] = ["en-US"]) -> String? {
    DictationCore.locale(wanted: wanted, preferred: preferred, supported: supported)
  }

  func testTheAppsLanguageAsTheDeviceHasIt() {
    XCTAssertEqual(pick("en", ["en-AU"]), "en-AU")
    XCTAssertEqual(pick("de", ["en-US", "de-AT"]), "de-AT")
    XCTAssertEqual(pick("en", ["de-DE"]), "en-US")
    XCTAssertEqual(pick("de"), "de-DE")
    XCTAssertEqual(pick("es", ["en-US"]), "es-ES")
  }

  func testARegionTheAppNamesIsKept() {
    XCTAssertEqual(pick("pt_BR", ["pt-PT"]), "pt-BR")
    XCTAssertEqual(pick("fr_CA", ["fr-FR"]), "fr-CA")
    XCTAssertEqual(pick("nb_NO"), "nb-NO")
  }

  func testARegionNobodyListensInFallsToItsLanguage() {
    XCTAssertEqual(pick("fr_CH", ["fr-CH"]), "fr-FR")
    XCTAssertEqual(pick("en", ["en-IL"]), "en-US")
  }

  func testChineseKeepsItsScript() {
    XCTAssertEqual(pick("zh_TW", ["zh-Hant-TW"]), "zh-TW")
    XCTAssertEqual(pick("zh_CN", ["zh-Hans-CN"]), "zh-CN")
    XCTAssertEqual(
      DictationCore.locale(wanted: "zh_TW", preferred: [], supported: ["zh-CN", "zh-HK"]), "zh-HK")
  }

  func testALanguageNobodyListensInFallsToTheDevices() {
    XCTAssertEqual(pick("sq", ["sq-AL", "de-DE"]), "de-DE")
    XCTAssertNil(pick("sq", ["sq-AL"]))
    XCTAssertNil(DictationCore.locale(wanted: "", preferred: [], supported: []))
  }

  func testItNeedsBothPermissions() {
    typealias A = DictationCore.Access
    XCTAssertEqual(DictationCore.access(speech: .granted, microphone: .granted), A.granted)
    XCTAssertEqual(DictationCore.access(speech: .notAsked, microphone: .granted), A.notAsked)
    XCTAssertEqual(DictationCore.access(speech: .notAsked, microphone: .denied), A.denied)
    XCTAssertEqual(DictationCore.access(speech: .restricted, microphone: .denied), A.restricted)
  }

  func testHowLoud() {
    XCTAssertEqual(DictationCore.level(rms: 0), 0)
    XCTAssertEqual(DictationCore.level(rms: .nan), 0)
    XCTAssertEqual(DictationCore.level(rms: 1), 1)
    XCTAssertEqual(DictationCore.level(rms: 0.0316), 0.5, accuracy: 0.01)
    let samples: [Float] = [0.5, -0.5, 0.5, -0.5]
    samples.withUnsafeBufferPointer { XCTAssertEqual(DictationCore.rms($0), 0.5) }
  }

  func testWhyItEnded() {
    XCTAssertEqual(
      DictationCore.ending(domain: "kAFAssistantErrorDomain", code: 1110, heard: false), "nothing")
    XCTAssertEqual(
      DictationCore.ending(domain: "kAFAssistantErrorDomain", code: 1110, heard: true), "done")
    XCTAssertEqual(DictationCore.ending(domain: "kLSRErrorDomain", code: 201, heard: true), "off")
    XCTAssertEqual(DictationCore.ending(domain: "x", code: 1, heard: false), "failed")
  }
}
