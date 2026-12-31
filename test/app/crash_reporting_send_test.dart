import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:store_services/store_services.dart';

/// With the native part off, a Dart error still reaches the server: over HTTP,
/// and without waiting for the native part to describe the device, which on a
/// Mac or iPhone it never does while off (docs/diagnostics.md).
///
/// Off a Mac this runs the same code with less to go wrong: only there does
/// the SDK ask the native part first.
void main() {
  test('an error is sent while the native part is off', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final received = Completer<String>();
    server.listen((request) async {
      final bytes = await request.expand((b) => b).toList();
      final gzipped = request.headers.value('content-encoding') == 'gzip';
      request.response.write('{"id":"${'a' * 32}"}');
      await request.response.close();
      final body = utf8.decode(
        gzipped ? gzip.decode(bytes) : bytes,
        allowMalformed: true,
      );
      if (body.contains('Bad state') && !received.isCompleted) {
        received.complete(body);
      }
    });

    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    // The test binding answers every request with a 400 of its own.
    HttpOverrides.global = null;
    const channel = MethodChannel('sentry_flutter');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) {
      return call.method == 'loadContexts'
          ? Completer<Object?>().future
          : Future.value();
    });
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await runWithCrashReporting(
      dsn: 'http://key@127.0.0.1:${server.port}/1',
      release: '0.0.0',
      native: false,
      shouldSend: () => true,
      redact: (text) => text.replaceAll('secret', '<redacted>'),
      appRunner: () {},
    );
    addTearDown(stopCrashReporting);
    final sent = await captureAppHang(
      message: 'Bad state: secret',
      fatal: false,
      timestamp: null,
      tags: const {},
      details: const {},
      fingerprint: const ['test'],
    ).timeout(const Duration(seconds: 10));

    expect(sent, isTrue);
    final body = await received.future.timeout(const Duration(seconds: 10));
    expect(body, contains('Bad state: <redacted>'));
    expect(body, isNot(contains('secret')));
  });
}
