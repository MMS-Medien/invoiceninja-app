import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:store_services/store_services.dart' as store;

/// Has the crash reporter watch for a frozen app only while the app is in
/// front (Mac and iPhone).
///
/// macOS gives an app nobody is looking at very little processor time, so
/// ordinary work there takes seconds and was reported as a freeze: 355 of
/// 376 Mac reports in December 2026 (docs/diagnostics.md).
class HangTrackingObserver with WidgetsBindingObserver {
  HangTrackingObserver({
    Future<void> Function({required bool on}) setTracking =
        store.setAppHangTracking,
  }) : _setTracking = setTracking;

  final Future<void> Function({required bool on}) _setTracking;

  /// The reporter starts out watching.
  bool _on = true;

  static bool get isSupported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.macOS ||
          defaultTargetPlatform == TargetPlatform.iOS);

  void attach() {
    if (!isSupported) return;
    WidgetsBinding.instance.addObserver(this);
    // An app opened behind others gets no change to report. Unknown yet
    // (null) is left watching.
    final now = WidgetsBinding.instance.lifecycleState;
    if (now != null) didChangeAppLifecycleState(now);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final on = state == AppLifecycleState.resumed;
    if (on == _on) return;
    _on = on;
    _setTracking(on: on);
  }
}
