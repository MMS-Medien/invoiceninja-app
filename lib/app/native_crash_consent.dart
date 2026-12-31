import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:admin/app/sentry_gate.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';

/// Whether the crash reporter's native part may run, remembered from the last
/// session for the next launch (docs/diagnostics.md).
///
/// A Dart error asks [sentryShouldSend] as it is sent. A native crash can't:
/// the native part reports it by itself on the next launch, before anybody is
/// signed in. So it is started only where the last account may send, and
/// stopped when that account signs out or one that may not signs in. A file, not a device preference:
/// it is read before the local store opens.
class NativeCrashConsent {
  NativeCrashConsent({Future<Directory> Function()? directory})
    : _directory = directory ?? getApplicationSupportDirectory;

  static const fileName = 'native_crash_reports_allowed';

  /// Boot waits on [read], so it is short.
  static const _readTimeout = Duration(seconds: 1);

  final Future<Directory> Function() _directory;
  Future<void> _writes = Future.value();
  ValueListenable<AuthSession?>? _session;
  VoidCallback? _onRefused;
  bool? _remembered;

  /// What [read] answered: whether the native part was started this run.
  bool _started = false;

  Future<File> _file() async =>
      File(p.join((await _directory()).path, fileName));

  /// Never known, or not readable: no.
  Future<bool> read() async {
    try {
      final allowed = await _file()
          .then((file) => file.exists())
          .timeout(_readTimeout);
      return _remembered = _started = allowed;
    } catch (_) {
      return false;
    }
  }

  /// Keeps the answer in step with [session]. [onRefused] runs once, when the
  /// native part was started and nobody who may send is signed in any more.
  void follow(
    ValueListenable<AuthSession?> session, {
    required VoidCallback onRefused,
  }) {
    _session = session;
    _onRefused = onRefused;
    session.addListener(_changed);
    _changed();
  }

  void _changed() {
    final allowed = sessionSendsErrors(_session?.value);
    if (_started && !allowed) {
      _started = false;
      _onRefused?.call();
    }
    if (allowed == _remembered) return;
    _remembered = allowed;
    _writes = _writes.then((_) => _write(allowed));
  }

  Future<void> _write(bool allowed) async {
    try {
      final file = await _file();
      if (allowed) {
        await file.create(recursive: true);
      } else if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Try again at the next change.
      if (_remembered == allowed) _remembered = null;
    }
  }

  @visibleForTesting
  Future<void> get writesDone => _writes;
}
