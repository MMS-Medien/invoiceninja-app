import 'dart:async';
import 'dart:io';

import 'package:admin/app/native_crash_consent.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

class _Session extends Fake implements AuthSession {
  _Session({required this.isHosted, required this.reportErrors});

  @override
  final bool isHosted;
  @override
  final bool reportErrors;
}

final _hosted = _Session(isHosted: true, reportErrors: false);
final _selfHostedOn = _Session(isHosted: false, reportErrors: true);
final _selfHostedOff = _Session(isHosted: false, reportErrors: false);

void main() {
  late Directory dir;
  late ValueNotifier<AuthSession?> session;
  late int refused;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('native_crash_consent');
    session = ValueNotifier(null);
    refused = 0;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  NativeCrashConsent consent() =>
      NativeCrashConsent(directory: () async => dir);

  /// What the next launch reads after [accounts] signed in, in turn.
  Future<bool> nextLaunchAfter(List<AuthSession?> accounts) async {
    final thisRun = consent();
    await thisRun.read();
    thisRun.follow(session, onRefused: () => refused++);
    for (final account in accounts) {
      session.value = account;
    }
    await thisRun.writesDone;
    return consent().read();
  }

  test('nothing known yet: off', () async {
    expect(await consent().read(), isFalse);
  });

  test('a hosted account: on, whatever its own setting', () async {
    expect(await nextLaunchAfter([_hosted]), isTrue);
    expect(refused, 0);
  });

  test('a self-hosted account: on only with its setting on', () async {
    expect(await nextLaunchAfter([_selfHostedOn]), isTrue);
    expect(refused, 0);
    session.value = null;
    refused = 0;
    expect(await nextLaunchAfter([_selfHostedOff]), isFalse);
  });

  test('never started: nothing to stop', () async {
    expect(await nextLaunchAfter([_selfHostedOff, null]), isFalse);
    expect(refused, 0);
  });

  test('started, then an account that may not send: stopped once', () async {
    session.value = _hosted;
    expect(await nextLaunchAfter([]), isTrue);
    expect(await nextLaunchAfter([_selfHostedOff, null]), isFalse);
    expect(refused, 1);
  });

  test('signing out stops it, and turns it off', () async {
    session.value = _hosted;
    expect(await nextLaunchAfter([]), isTrue);
    expect(refused, 0);
    expect(await nextLaunchAfter([null]), isFalse);
    expect(refused, 1);
  });

  test('quick changes end on the last one', () async {
    expect(
      await nextLaunchAfter([_hosted, null, _selfHostedOff, _hosted]),
      isTrue,
    );
  });

  test('a session already there is followed from the start', () async {
    session.value = _hosted;
    expect(await nextLaunchAfter([]), isTrue);
  });

  test(
    'an unreadable or stalled folder reads as off, and never throws',
    () async {
      final broken = NativeCrashConsent(
        directory: () async => throw const FileSystemException('no folder'),
      );
      expect(await broken.read(), isFalse);
      broken.follow(session, onRefused: () {});
      session.value = _hosted;
      await broken.writesDone;

      final stalled = NativeCrashConsent(
        directory: () => Completer<Directory>().future,
      );
      expect(await stalled.read(), isFalse);
    },
  );
}
