import 'package:admin/app/hang_tracking_observer.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<bool> calls;
  late HangTrackingObserver observer;

  setUp(() {
    calls = [];
    observer = HangTrackingObserver(
      setTracking: ({required bool on}) async => calls.add(on),
    );
  });

  void attachOn(WidgetTester tester, TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => tester.binding.removeObserver(observer));
    observer.attach();
    debugDefaultTargetPlatformOverride = null;
  }

  testWidgets('watches only while the app is in front', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    attachOn(tester, TargetPlatform.macOS);
    expect(calls, isEmpty);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(calls, [false]);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(calls, [false, true]);
  });

  testWidgets('an app opened behind others starts paused', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    attachOn(tester, TargetPlatform.macOS);
    expect(calls, [false]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('does nothing on Windows, Linux and Android', (tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.android,
    ]) {
      attachOn(tester, platform);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    expect(calls, isEmpty);
  });
}
