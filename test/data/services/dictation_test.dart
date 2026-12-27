import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/dictation.dart';

/// The device's speech recognition over its channel (docs/ai-assistant.md
/// § Dictation).
void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel(ChannelDictation.kChannel);

  ChannelDictation on(
    TargetPlatform platform,
    Object? Function(MethodCall call) native,
  ) {
    messenger.setMockMethodCallHandler(channel, (call) async => native(call));
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    return ChannelDictation(platform: platform);
  }

  Future<void> say(Map<String, Object?> event) =>
      messenger.handlePlatformMessage(
        ChannelDictation.kChannel,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('event', event),
        ),
        (_) {},
      );

  test(
    'there is none on Windows and Linux, or without a native half',
    () async {
      for (final p in [TargetPlatform.windows, TargetPlatform.linux]) {
        final d = on(p, (_) => fail('asked'));
        expect((await d.status('en')).access, DictationAccess.unavailable);
      }
      messenger.setMockMethodCallHandler(channel, null);
      final bare = ChannelDictation(platform: TargetPlatform.android);
      expect((await bare.status('en')).access, DictationAccess.unavailable);
      expect(await bare.request(), DictationAccess.unavailable);
    },
  );

  test('where it stands', () async {
    final d = on(TargetPlatform.macOS, (call) {
      expect(call.arguments, {'locale': 'pt_BR'});
      return {'access': 'denied', 'onDevice': true, 'blocked': 'speech'};
    });
    final status = await d.status('pt_BR');
    expect(status.access, DictationAccess.denied);
    expect(status.onDevice, isTrue);
    expect(status.speechBlocked, isTrue);
  });

  test(
    'its events, until the end; a late one of the last is dropped',
    () async {
      final ids = <int>[];
      final d = on(TargetPlatform.iOS, (call) {
        if (call.method != 'start') return null;
        ids.add((call.arguments as Map)['id'] as int);
        return true;
      });
      final first = <DictationEvent>[];
      d.listen('en').listen(first.add);
      await pumpEventQueue();
      await d.cancel();
      final events = <DictationEvent>[];
      var closed = false;
      d.listen('en').listen(events.add, onDone: () => closed = true);
      await pumpEventQueue();
      await say({'id': ids.first, 'type': 'words', 'text': 'late'});
      await say({
        'id': ids.last,
        'type': 'words',
        'text': 'hi',
        'settled': true,
      });
      await say({'id': ids.last, 'type': 'level', 'level': 7});
      await say({'id': ids.last, 'type': 'whatever'});
      await say({'id': ids.last, 'type': 'ended', 'reason': 'done'});
      await pumpEventQueue();
      expect(first, isEmpty);
      expect(events, hasLength(3));
      expect(
        events[0],
        isA<DictationWords>()
            .having((w) => w.text, 'text', 'hi')
            .having((w) => w.settled, 'settled', isTrue),
      );
      expect((events[1] as DictationLevel).level, 1);
      expect((events[2] as DictationEnded).reason, DictationEnd.done);
      expect(closed, isTrue);
    },
  );

  test('one that never starts says so', () async {
    for (final answer in [false, null]) {
      final d = on(TargetPlatform.android, (_) => answer);
      final events = await d.listen('en').toList();
      expect((events.single as DictationEnded).reason, DictationEnd.failed);
    }
  });
}
