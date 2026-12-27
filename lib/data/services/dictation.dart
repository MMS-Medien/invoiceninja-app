import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What the user says, as text, from the device's own speech recognition
/// (docs/ai-assistant.md § Dictation).
///
/// One channel, `invoice_ninja/dictation`, answered by
/// `ios/Runner/Dictation.swift` in the iOS and macOS runners and by
/// `DictationChannel.kt` on Android. Everywhere else there is none, and no
/// microphone is shown. Nothing here logs: what is said to the assistant never
/// reaches a log (`test/lint/assistant_content_not_logged_test.dart`).
abstract class Dictation {
  /// Whether it can listen in [locale], and where the permission stands.
  /// Never asks for anything.
  Future<DictationStatus> status(String locale);

  /// The system's own question (on Apple two: the microphone, then speech
  /// recognition), after the app's explanation.
  Future<DictationAccess> request();

  /// Listens until [stop], [cancel] or the device's own end. The stream closes
  /// after its [DictationEnded]; one listener.
  Stream<DictationEvent> listen(String locale);

  /// No more sound; the words said until now are still finished.
  Future<void> stop();

  /// Over at once, with no more events.
  Future<void> cancel();
}

enum DictationAccess {
  /// The system hasn't asked yet, or may ask again.
  notAsked,
  granted,

  /// Refused: only the system's settings can change it.
  denied,

  /// Blocked by a profile (Screen Time, a managed device).
  restricted,

  /// No speech recognition here, or none in this language.
  unavailable,
}

@immutable
class DictationStatus {
  const DictationStatus(
    this.access, {
    this.onDevice = false,
    this.speechBlocked = false,
  });

  static const unavailable = DictationStatus(DictationAccess.unavailable);

  final DictationAccess access;

  /// The sound never leaves the device. False: Apple's or the phone's speech
  /// service may use its servers.
  final bool onDevice;

  /// Of the two permissions on Apple, it is speech recognition that is off.
  final bool speechBlocked;
}

sealed class DictationEvent {
  const DictationEvent();
}

/// What was heard so far. After a pause a recognizer may start again from
/// nothing: [settled] says the words before it are finished.
class DictationWords extends DictationEvent {
  const DictationWords(this.text, {this.settled = false});

  final String text;
  final bool settled;
}

/// How loud it is, 0 to 1.
class DictationLevel extends DictationEvent {
  const DictationLevel(this.level);

  final double level;
}

enum DictationEnd {
  /// Words came.
  done,

  /// Nobody said anything it could make out.
  nothing,
  denied,

  /// The system's own dictation is switched off.
  off,
  failed,
}

class DictationEnded extends DictationEvent {
  const DictationEnded(this.reason);

  final DictationEnd reason;
}

DictationAccess parseDictationAccess(Object? raw) => switch (raw) {
  'notAsked' => DictationAccess.notAsked,
  'granted' => DictationAccess.granted,
  'denied' => DictationAccess.denied,
  'restricted' => DictationAccess.restricted,
  _ => DictationAccess.unavailable,
};

/// The channel's event, or null for one this build doesn't know.
DictationEvent? parseDictationEvent(Map<Object?, Object?> raw) =>
    switch (raw['type']) {
      'words' => DictationWords(
        '${raw['text'] ?? ''}',
        settled: raw['settled'] == true,
      ),
      'level' => DictationLevel(switch (raw['level']) {
        final num n when n.isFinite => n.toDouble().clamp(0, 1),
        _ => 0,
      }),
      'ended' => DictationEnded(switch (raw['reason']) {
        'done' => DictationEnd.done,
        'nothing' => DictationEnd.nothing,
        'denied' => DictationEnd.denied,
        'off' => DictationEnd.off,
        _ => DictationEnd.failed,
      }),
      _ => null,
    };

class ChannelDictation implements Dictation {
  ChannelDictation({MethodChannel? channel, TargetPlatform? platform})
    : _channel = channel ?? const MethodChannel(kChannel),
      _platform = platform;

  /// The one the app uses: the device has one microphone, and the channel one
  /// handler.
  static final ChannelDictation shared = ChannelDictation();

  /// Same name as the native halves'.
  static const String kChannel = 'invoice_ninja/dictation';

  final MethodChannel _channel;
  final TargetPlatform? _platform;

  StreamController<DictationEvent>? _events;

  /// Which dictation an event is of: a late one of the last is dropped.
  int _id = 0;

  bool get _supported =>
      !kIsWeb &&
      switch (_platform ?? defaultTargetPlatform) {
        TargetPlatform.iOS ||
        TargetPlatform.macOS ||
        TargetPlatform.android => true,
        _ => false,
      };

  /// Null where there is no native half, or it failed.
  Future<Object?> _call(String method, [Object? arguments]) async {
    if (!_supported) return null;
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<DictationStatus> status(String locale) async {
    final raw = await _call('status', {'locale': locale});
    if (raw is! Map) return DictationStatus.unavailable;
    return DictationStatus(
      parseDictationAccess(raw['access']),
      onDevice: raw['onDevice'] == true,
      speechBlocked: raw['blocked'] == 'speech',
    );
  }

  @override
  Future<DictationAccess> request() async =>
      parseDictationAccess(await _call('request'));

  @override
  Stream<DictationEvent> listen(String locale) {
    unawaited(_events?.close());
    final id = ++_id;
    final events = _events = StreamController<DictationEvent>();
    _channel.setMethodCallHandler(_onCall);
    unawaited(
      _call('start', {'id': id, 'locale': locale}).then((started) {
        if (started != true && id == _id) {
          _add(const DictationEnded(DictationEnd.failed));
        }
      }),
    );
    return events.stream;
  }

  Future<void> _onCall(MethodCall call) async {
    if (call.method != 'event') return;
    final raw = call.arguments;
    if (raw is! Map || raw['id'] != _id) return;
    if (parseDictationEvent(raw) case final event?) _add(event);
  }

  void _add(DictationEvent event) {
    final events = _events;
    if (events == null || events.isClosed) return;
    events.add(event);
    if (event is DictationEnded) {
      _events = null;
      unawaited(events.close());
    }
  }

  @override
  Future<void> stop() async => _call('stop');

  @override
  Future<void> cancel() async {
    _id++;
    unawaited(_events?.close());
    _events = null;
    await _call('cancel');
  }
}
