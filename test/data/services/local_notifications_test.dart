import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/local_notifications.dart';

/// Answers the start as the Mac and iPhone do when no permission is asked for
/// with it: false.
class _Plugin extends Fake implements FlutterLocalNotificationsPlugin {
  bool refuses = false;
  bool accepts = false;
  int shown = 0;
  int scheduled = 0;

  @override
  dynamic noSuchMethod(Invocation i) => switch (i.memberName) {
    #initialize => Future<bool?>.value(accepts),
    #zonedSchedule => Future<void>.sync(() => scheduled++),
    #cancel => Future<void>.value(),
    #getNotificationAppLaunchDetails =>
      Future<NotificationAppLaunchDetails?>.value(),
    #show =>
      refuses
          ? Future<void>.error(StateError('refused'))
          : Future<void>.sync(() => shown++),
    _ => super.noSuchMethod(i),
  };
}

void main() {
  Future<LocalNotifications> start(_Plugin plugin) async {
    final n = LocalNotifications(plugin: plugin);
    await n.start(
      channelName: 'c',
      channelDescription: 'd',
      categories: const {},
    );
    return n;
  }

  Future<bool> show(LocalNotifications n) =>
      n.show(id: 1, title: 't', body: 'b', payload: 'p');

  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('false from the start is no refusal on the Mac and iPhone, or nothing '
      'could ever be asked or shown; on Windows it is', () async {
    for (final (platform, ready) in [
      (TargetPlatform.macOS, true),
      (TargetPlatform.iOS, true),
      (TargetPlatform.windows, false),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      final plugin = _Plugin();
      final n = await start(plugin);
      expect(n.isReady, ready, reason: '$platform');
      expect(await show(n), ready, reason: '$platform');
      expect(plugin.shown, ready ? 1 : 0, reason: '$platform');
      n.dispose();
    }
  });

  test('on Android the money brief goes to the app\'s own side, which tags it '
      'for the watch; nothing else does', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(LocalNotifications.briefChannel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(
        LocalNotifications.briefChannel,
        null,
      ),
    );
    final plugin = _Plugin();
    final n = LocalNotifications(plugin: plugin);
    // Before the start: what an earlier run planned is still there.
    await n.cancel(7111);
    expect(calls.single.method, 'cancel');
    calls.clear();
    plugin.accepts = true;
    await n.start(
      channelName: 'c',
      channelDescription: 'd',
      briefChannelName: 'Daily money brief',
      categories: const {},
    );
    final at = DateTime.utc(2026, 10, 14, 12);
    Future<void> schedule(LocalNotificationChannel channel) => n.schedule(
      id: 7111,
      at: at,
      title: 't',
      body: 'b',
      payload: 'money_brief:co1',
      channel: channel,
    );
    await schedule(LocalNotificationChannel.moneyBrief);
    expect(calls.map((c) => c.method), ['cancel', 'schedule']);
    expect(calls.last.arguments, {
      'id': 7111,
      'at': at.millisecondsSinceEpoch,
      'title': 't',
      'body': 'b',
      'company': 'co1',
      'channelName': 'Daily money brief',
    });
    expect(plugin.scheduled, 0);
    calls.clear();
    await schedule(LocalNotificationChannel.timeTracking);
    expect(calls.map((c) => c.method), ['cancel']);
    expect(plugin.scheduled, 1);
    n.dispose();
  });

  test('one the system refused is not said to have shown', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final n = await start(_Plugin()..refuses = true);
    expect(await show(n), isFalse);
    n.dispose();
  });
}
