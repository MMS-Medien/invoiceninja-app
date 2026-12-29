#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif
import AVFoundation
import Foundation
import Speech

/// The Apple half of `invoice_ninja/dictation` (`ChannelDictation` in Dart),
/// one file for iOS and macOS (the macOS Runner compiles it from here): what
/// the user says to the AI assistant, as text (docs/ai-assistant.md
/// § Dictation).
///
/// Recognized on the device wherever it can be, and then only there
/// (`requiresOnDeviceRecognition`); otherwise by Apple, which `status` tells
/// Dart, whose explanation says so before the system asks. The sound is never
/// written anywhere, and neither it nor the words are ever logged. The
/// microphone runs from a tap until the stop, never on its own.
enum Dictation {
  /// Same name as `ChannelDictation.kChannel`.
  static let channelName = "invoice_ninja/dictation"

  /// Held so the handler outlives `register`.
  private static var channel: FlutterMethodChannel?
  private static var session: DictationSession?

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      let locale = args["locale"] as? String ?? ""
      let id = args["id"] as? Int ?? 0
      switch call.method {
      case "status":
        let recognizer = recognizer(for: locale)
        result([
          "access": (recognizer == nil ? .unavailable : access()).rawValue,
          "onDevice": recognizer?.supportsOnDeviceRecognition ?? false,
          // Which of the two switches to send the user to.
          "blocked": speech() == .denied && microphone() == .granted ? "speech" : "microphone",
        ])
      case "request":
        request(result)
      case "start":
        session?.cancel()
        session = nil
        guard access() == .granted, let recognizer = recognizer(for: locale) else {
          return result(false)
        }
        let started = DictationSession(recognizer: recognizer) { event in
          var event = event
          event["id"] = id
          DispatchQueue.main.async { Self.channel?.invokeMethod("event", arguments: event) }
        }
        session = started
        started.start()
        result(true)
      case "stop":
        session?.stop()
        result(nil)
      case "cancel":
        session?.cancel()
        session = nil
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  private static func recognizer(for wanted: String) -> SFSpeechRecognizer? {
    guard
      let id = DictationCore.locale(
        wanted: wanted, preferred: Locale.preferredLanguages,
        supported: SFSpeechRecognizer.supportedLocales().map(\.identifier))
    else { return nil }
    return SFSpeechRecognizer(locale: Locale(identifier: id))
  }

  private static func speech() -> DictationCore.Access {
    switch SFSpeechRecognizer.authorizationStatus() {
    case .authorized: return .granted
    case .denied: return .denied
    case .restricted: return .restricted
    case .notDetermined: return .notAsked
    @unknown default: return .denied
    }
  }

  private static func microphone() -> DictationCore.Access {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .authorized: return .granted
    case .denied: return .denied
    case .restricted: return .restricted
    case .notDetermined: return .notAsked
    @unknown default: return .denied
    }
  }

  private static func access() -> DictationCore.Access {
    DictationCore.access(speech: speech(), microphone: microphone())
  }

  /// The microphone first: refused, the second question is never asked.
  private static func request(_ result: @escaping FlutterResult) {
    let answer = { DispatchQueue.main.async { result(access().rawValue) } }
    let askSpeech = {
      if speech() != .notAsked { return answer() }
      SFSpeechRecognizer.requestAuthorization { _ in answer() }
    }
    if microphone() != .notAsked {
      if microphone() == .granted { askSpeech() } else { answer() }
      return
    }
    AVCaptureDevice.requestAccess(for: .audio) { granted in
      if granted { askSpeech() } else { answer() }
    }
  }
}

/// One dictation, from the tap to its end. Everything runs on [queue], one for
/// all of them: opening the microphone can take a moment, and the last one must
/// have given the audio session back before the next takes it.
private final class DictationSession {
  private let recognizer: SFSpeechRecognizer
  private let send: ([String: Any]) -> Void
  private static let queue = DispatchQueue(label: "invoice_ninja.dictation")
  private let queue = DictationSession.queue
  private let engine = AVAudioEngine()
  private var request = SFSpeechAudioBufferRecognitionRequest()
  private var task: SFSpeechRecognitionTask?
  private var heard = false
  private var ended = false
  private var tapped = false
  private var stopping = false
  private var opened = Date.distantPast
  private var reopened = false
  private var observers: [NSObjectProtocol] = []
  #if os(iOS)
    private var before: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
  #endif

  init(recognizer: SFSpeechRecognizer, send: @escaping ([String: Any]) -> Void) {
    self.recognizer = recognizer
    self.send = send
    let operations = OperationQueue()
    operations.underlyingQueue = queue
    recognizer.queue = operations
  }

  func start() {
    queue.async { [self] in
      if ended { return }
      do { try open() } catch { end("failed") }
    }
  }

  /// No more sound; what was said is finished, then `ended` comes.
  func stop() {
    queue.async { [self] in finish() }
  }

  private func finish() {
    if ended || stopping { return }
    stopping = true
    closeMicrophone()
    request.endAudio()
    task?.finish()
  }

  /// Another microphone, or this one changing under us. macOS also says so a
  /// moment after the engine's own start, which with a headset switching to its
  /// microphone does stop the engine: that once, it opens again.
  private func microphoneChanged() {
    queue.async { [self] in
      if ended || stopping || engine.isRunning { return }
      guard !heard, !reopened, Date().timeIntervalSince(opened) < 2 else { return finish() }
      reopened = true
      closeMicrophone()
      request.endAudio()
      task?.cancel()
      do { try listen() } catch { end("failed") }
    }
  }

  /// Over at once, and nothing more is said of it.
  func cancel() {
    queue.async { [self] in
      if ended { return }
      ended = true
      close()
    }
  }

  private func open() throws {
    #if os(iOS)
      let audio = AVAudioSession.sharedInstance()
      before = (audio.category, audio.mode, audio.categoryOptions)
      try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
      try audio.setActive(true, options: .notifyOthersOnDeactivation)
      observe(AVAudioSession.interruptionNotification, of: audio) { $0.stop() }
    #endif
    observe(.AVAudioEngineConfigurationChange, of: engine) { $0.microphoneChanged() }
    opened = Date()
    try listen()
  }

  /// Opens the microphone, as it is now, for a request of its own.
  private func listen() throws {
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.taskHint = .dictation
    if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
    if #available(iOS 16.0, macOS 13.0, *) { request.addsPunctuation = true }
    self.request = request

    let input = engine.inputNode
    let format = input.outputFormat(forBus: 0)
    // No microphone at all (a Mac mini): a tap on this format would trap.
    guard format.sampleRate > 0, format.channelCount > 0 else { return end("failed") }
    var last = Date.distantPast
    input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
      guard let self else { return }
      request.append(buffer)
      let now = Date()
      guard now.timeIntervalSince(last) >= 0.08, let samples = buffer.floatChannelData?[0] else {
        return
      }
      last = now
      let loud = DictationCore.rms(
        UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
      self.send(["type": "level", "level": DictationCore.level(rms: loud)])
    }
    tapped = true
    engine.prepare()
    try engine.start()
    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      // The one a headset's switch cut short has nothing more to say.
      guard let self, self.request === request else { return }
      self.recognized(result, error)
    }
  }

  private func recognized(_ result: SFSpeechRecognitionResult?, _ error: Error?) {
    if ended { return }
    if let result {
      let text = result.bestTranscription.formattedString
      if !text.isEmpty {
        heard = true
        // Metadata comes at the end of an utterance; what follows a pause may
        // start again from nothing, which Dart puts together.
        send([
          "type": "words", "text": text,
          "settled": result.speechRecognitionMetadata != nil || result.isFinal,
        ])
      }
      if result.isFinal { return end(heard ? "done" : "nothing") }
    }
    if let error = error as NSError? {
      end(DictationCore.ending(domain: error.domain, code: error.code, heard: heard))
    }
  }

  private func observe(
    _ name: Notification.Name, of object: AnyObject, then: @escaping (DictationSession) -> Void
  ) {
    observers.append(
      NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) {
        [weak self] _ in if let self { then(self) }
      })
  }

  private func end(_ reason: String) {
    if ended { return }
    ended = true
    close()
    send(["type": "ended", "reason": reason])
  }

  private func closeMicrophone() {
    if tapped { engine.inputNode.removeTap(onBus: 0) }
    tapped = false
    if engine.isRunning { engine.stop() }
  }

  private func close() {
    observers.forEach(NotificationCenter.default.removeObserver)
    observers = []
    closeMicrophone()
    request.endAudio()
    task?.cancel()
    task = nil
    #if os(iOS)
      guard let was = before else { return }
      before = nil
      let audio = AVAudioSession.sharedInstance()
      // Gives the user's music its volume back.
      try? audio.setActive(false, options: .notifyOthersOnDeactivation)
      try? audio.setCategory(was.0, mode: was.1, options: was.2)
    #endif
  }
}
