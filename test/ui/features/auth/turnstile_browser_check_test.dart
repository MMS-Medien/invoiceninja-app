import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/auth/widgets/turnstile_browser_check.dart';

import '../../../_localization_helper.dart';

/// Cloudflare's check in the browser, for a device with no web view
/// (docs/signup-turnstile.md): the app takes one token, on this computer, from
/// the check it opened and no other.

/// A plain socket: `flutter_test` replaces `HttpClient` with one that answers
/// 400 to everything.
Future<String> _get(int port, String target, {String method = 'GET'}) async {
  final socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
  socket.write(
    '$method $target HTTP/1.1\r\nHost: 127.0.0.1\r\n'
    'Connection: close\r\n\r\n',
  );
  await socket.flush();
  final answer = await utf8.decoder.bind(socket).join();
  socket.destroy();
  return answer;
}

void main() {
  test('takes the token that carries its state, and nothing else', () async {
    final listener = await TurnstileBrowserListener.start(
      title: 'Invoice Ninja',
      message: 'Done <b>now</b>',
    );
    addTearDown(listener.close);
    var got = '';
    unawaited(listener.token.then((t) => got = t));

    final refused = [
      await _get(listener.port, '/?state=other&token=bad'),
      await _get(listener.port, '/?token=bad'),
      await _get(listener.port, '/?state=${listener.state}'),
      await _get(listener.port, '/x?state=${listener.state}&token=bad'),
      await _get(
        listener.port,
        '/?state=${listener.state}&token=bad',
        method: 'POST',
      ),
      await _get(
        listener.port,
        '/?state=${listener.state}&token=${'a' * 2049}',
      ),
    ];
    for (final answer in refused) {
      expect(answer, startsWith('HTTP/1.1 404'));
    }
    expect(got, isEmpty);

    final page = await _get(
      listener.port,
      '/?state=${listener.state}&token=0.good_-',
    );
    expect(page, startsWith('HTTP/1.1 200'));
    expect(page, contains('Done &lt;b&gt;now&lt;'));
    expect(page.toLowerCase(), contains('cache-control: no-store'));
    expect(await listener.token, '0.good_-');
  });

  testWidgets('opens the check with a port and a state, and closes itself on '
      'the token', (tester) async {
    Uri? opened;
    String? token;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => token = await showTurnstileBrowserCheck(
              context,
              open: (uri) async {
                opened = uri;
                return true;
              },
            ),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('go'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('turnstile_open_browser')));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(opened!.host, 'admin.invoicing.co');
    expect(opened!.path, '/turnstile');
    final q = opened!.queryParameters;
    expect(q['state'], hasLength(32));

    await tester.runAsync(
      () => _get(int.parse(q['port']!), '/?state=${q['state']}&token=tok'),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(token, 'tok');
    await tester.pump(const Duration(seconds: 3));
  });
}
