import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/logging.dart';
import 'package:admin/app/web_error_reporter.dart';

void main() {
  group('sentryEnvelopeUrl', () {
    test('the envelope endpoint, the key in the query', () {
      expect(
        '${sentryEnvelopeUrl('https://abc123@errors.example.com/42')}',
        'https://errors.example.com/api/42/envelope/'
            '?sentry_key=abc123&sentry_version=7',
      );
    });

    test('a port, a path prefix, an old-style secret and stray spaces', () {
      expect(
        '${sentryEnvelopeUrl(' http://k:secret@localhost:9000/sentry/7/ \n')}',
        'http://localhost:9000/sentry/api/7/envelope/'
            '?sentry_key=k&sentry_version=7',
      );
    });

    test('an empty or malformed DSN reports nothing', () {
      for (final dsn in [
        '',
        '   ',
        'nonsense',
        'https://errors.example.com/42',
        'https://key@errors.example.com',
        'https://key@errors.example.com/project',
        'ftp://key@errors.example.com/42',
        'https://key@/42',
        'https://%zz@host/1',
      ]) {
        expect(sentryEnvelopeUrl(dsn), isNull, reason: '"$dsn"');
      }
    });
  });

  group('parseWebStackTrace', () {
    List<List<Object?>> parse(String trace) => [
      for (final f in parseWebStackTrace(trace))
        [f.file, f.function, f.line, f.column],
    ];

    test('WebAssembly in Chromium: the byte offset is the column', () {
      expect(
        parse(
          '''
Error
    at https://admin.invoicing.co/main.dart.wasm?v=0f1e2d3c4b5a:wasm-function[2345]:0x1a2b3c
    at M (https://admin.invoicing.co/main.dart.wasm?v=0f1e2d3c4b5a:wasm-function[17]:0x10)
    at wasm://wasm/00f3a1b2:wasm-function[9]:0xff
    at https://admin.invoicing.co/canvaskit/skwasm.wasm:wasm-function[4]:0x2''',
        ),
        [
          ['main.dart.wasm', 'wasm-function[2345]', 1, 0x1a2b3c + 1],
          ['main.dart.wasm', 'wasm-function[17]', 1, 0x11],
          ['main.dart.wasm', 'wasm-function[9]', 1, 0x100],
          ['skwasm.wasm', 'wasm-function[4]', 1, 3],
        ],
      );
    });

    test('WebAssembly in Firefox and Safari', () {
      expect(
        parse('''
@https://admin.invoicing.co/main.dart.wasm?v=0f1e:wasm-function[12]:0x1ab
<?>.wasm-function[34]@[wasm code]'''),
        [
          ['main.dart.wasm', 'wasm-function[12]', 1, 0x1ac],
          // Safari gives no offset: the function number is all there is.
          ['main.dart.wasm', 'wasm-function[34]', null, null],
        ],
      );
    });

    test('JavaScript in Chromium, Firefox and Safari', () {
      expect(
        parse('''
TypeError: Cannot read properties of null (reading 'aB')
    at Object.aBc (https://admin.invoicing.co/main.dart.js?v=0f1e:1234:56)
    at https://admin.invoicing.co/main.dart.js?v=0f1e:7:8
    at bqR.\$1 (blob:https://admin.invoicing.co/0b9c-11:90:12)
cD@https://admin.invoicing.co/main.dart.js?v=0f1e:3:4
@blob:https://admin.invoicing.co/0b9c-11:5:6
    at Array.forEach (<anonymous>)'''),
        [
          ['main.dart.js', 'Object.aBc', 1234, 56],
          ['main.dart.js', null, 7, 8],
          ['main.dart.js', r'bqR.$1', 90, 12],
          ['main.dart.js', 'cD', 3, 4],
          ['main.dart.js', null, 5, 6],
        ],
      );
    });

    test('no trace, no frames', () => expect(parse(''), isEmpty));
  });

  test('the browser and its system come out of the user agent', () {
    Map<String, Object?> of(String ua) => userAgentContexts(ua);
    const webkit = 'AppleWebKit/537.36 (KHTML, like Gecko)';
    expect(
      of(
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) $webkit '
        'Chrome/143.0.0.0 Safari/537.36',
      ),
      {
        'browser': {'name': 'Chrome', 'version': '143.0.0.0'},
        'os': {'name': 'macOS'},
      },
    );
    expect(
      of(
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) $webkit '
        'Chrome/143.0.0.0 Safari/537.36 Edg/143.0.1.2',
      ),
      {
        'browser': {'name': 'Edge', 'version': '143.0.1.2'},
        'os': {'name': 'Windows', 'version': '>=10'},
      },
    );
    expect(
      of(
        'Mozilla/5.0 (iPhone; CPU iPhone OS 26_2 like Mac OS X) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.2 '
        'Mobile/15E148 Safari/604.1',
      ),
      {
        'browser': {'name': 'Safari', 'version': '26.2'},
        'os': {'name': 'iOS', 'version': '26.2'},
      },
    );
    expect(
      of(
        'Mozilla/5.0 (Linux; Android 16; Pixel 9) $webkit '
        'Chrome/143.0.0.0 Mobile Safari/537.36',
      ),
      {
        'browser': {'name': 'Chrome', 'version': '143.0.0.0'},
        'os': {'name': 'Android', 'version': '16'},
      },
    );
    expect(
      of(
        'Mozilla/5.0 (X11; Linux x86_64; rv:147.0) Gecko/20100101 '
        'Firefox/147.0',
      ),
      {
        'browser': {'name': 'Firefox', 'version': '147.0'},
        'os': {'name': 'Linux'},
      },
    );
    expect(of(''), isEmpty);
  });

  group('WebErrorReporter', () {
    final url = sentryEnvelopeUrl('https://k@errors.example.com/42')!;
    late List<String> sent;
    late bool allowed;
    late WebErrorReporter reporter;

    WebErrorReporter build({void Function(Uri, String)? send}) =>
        WebErrorReporter(
          url: url,
          release: '5.1.51',
          renderer: 'skwasm',
          userAgent: 'Mozilla/5.0 (X11; Linux x86_64) Firefox/147.0',
          shouldSend: () => allowed,
          redact: redact,
          send:
              send ??
              (to, envelope) {
                expect(to, url);
                sent.add(envelope);
              },
          now: () => DateTime.utc(2026, 12, 31, 12),
        );

    setUp(() {
      sent = [];
      allowed = true;
      reporter = build();
    });

    Map<String, dynamic> event([int i = 0]) =>
        jsonDecode(sent[i].split('\n')[2]) as Map<String, dynamic>;
    Map<String, dynamic> exception() =>
        ((event()['exception'] as Map)['values'] as List).single
            as Map<String, dynamic>;
    StackTrace stackAt(int offset) => StackTrace.fromString(
      '    at https://h/main.dart.wasm:wasm-function[1]:0x$offset\n'
      '    at https://h/main.dart.wasm:wasm-function[2]:0x20',
    );

    test('sends an envelope Sentry reads: header, item header, event', () {
      reporter
        ..addNavigationBreadcrumb(from: '', to: '/clients')
        ..addNavigationBreadcrumb(from: '/clients', to: '/clients/:id')
        ..record(StateError('boom'), stackAt(10), mechanism: 'runZonedGuarded');

      final lines = sent.single.split('\n');
      expect(lines, hasLength(4));
      expect(lines.last, isEmpty);
      final header = jsonDecode(lines[0]) as Map;
      expect(jsonDecode(lines[1]), {'type': 'event'});
      final e = event();
      expect(header['event_id'], matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(e['event_id'], header['event_id']);
      expect(e['release'], '5.1.51');
      expect(e['transaction'], '/clients/:id');
      expect(e['timestamp'], '2026-12-31T12:00:00.000Z');
      expect(e['tags'], {'renderer': 'skwasm'});
      expect(e['contexts'], {
        'browser': {'name': 'Firefox', 'version': '147.0'},
        'os': {'name': 'Linux'},
      });
      expect(
        [
          for (final b in (e['breadcrumbs'] as Map)['values'] as List)
            (b as Map)['data'],
        ],
        [
          {'from': '', 'to': '/clients'},
          {'from': '/clients', 'to': '/clients/:id'},
        ],
      );
      expect(exception()['type'], 'StateError');
      expect(exception()['value'], 'Bad state: boom');
      expect(exception()['mechanism'], {
        'type': 'runZonedGuarded',
        'handled': false,
      });
      final frames = (exception()['stacktrace'] as Map)['frames'] as List;
      expect(
        [for (final f in frames) (f as Map)['function']],
        ['wasm-function[2]', 'wasm-function[1]'],
        reason: 'Sentry wants the innermost call last',
      );
      expect((frames.last as Map)['abs_path'], 'app:///main.dart.wasm');
      expect(sent.single, isNot(contains('https://h/')));
    });

    test('asks for no IP address, and names nobody', () {
      reporter.record(StateError('boom'), null, mechanism: 'm');
      final e = event();
      expect(e['user'], {'ip_address': null, 'geo': <String, Object?>{}});
      // `javascript` is one of the platforms Sentry fills the address in for.
      expect(e['platform'], 'other');
      expect((e['sdk'] as Map)['settings'], {'infer_ip': 'never'});
      expect(e, isNot(contains('request')));
    });

    test('the text is scrubbed, and no URL keeps its query', () {
      reporter.record(
        Exception(
          'failed {"password":"hunter2"} '
          'uri=https://invoicing.co/api/v1/clients?filter=Jane%20Doe&page=1, '
          'at https://admin.invoicing.co/#/clients/Wpmbk5ezJn?company=X',
        ),
        null,
        mechanism: 'm',
      );
      expect(sent.single, isNot(contains('hunter2')));
      expect(sent.single, isNot(contains('Jane')));
      expect(sent.single, isNot(contains('Wpmbk5ezJn')));
      expect(
        exception()['value'],
        contains('uri=https://invoicing.co/api/v1/clients'),
      );
    });

    test('a stack in no known format goes as text, scrubbed too', () {
      reporter.record(
        StateError('boom'),
        StackTrace.fromString('odd https://h/x?token=1 {"token":"t0k"}'),
        mechanism: 'm',
      );
      expect((event()['extra'] as Map)['stack'], contains('odd https://h/x'));
      expect(sent.single, isNot(contains('t0k')));
      expect(sent.single, isNot(contains('token=1')));
    });

    test('nothing leaves while the policy says no, and it is asked each '
        'time', () {
      allowed = false;
      reporter.record(StateError('before'), null, mechanism: 'm');
      expect(sent, isEmpty);
      allowed = true;
      reporter.record(StateError('before'), null, mechanism: 'm');
      expect(sent, hasLength(1));
      allowed = false;
      reporter.record(StateError('after'), null, mechanism: 'm');
      expect(sent, hasLength(1));
    });

    test('the same error is one report, whatever its numbers', () {
      for (var i = 0; i < 5; i++) {
        reporter.record(
          RangeError.index(i, const <int>[], 'index', 'at $i'),
          stackAt(10),
          mechanism: 'm',
        );
      }
      expect(sent, hasLength(1));
      reporter.record(
        RangeError.index(1, const <int>[], 'index', 'at 1'),
        stackAt(11),
        mechanism: 'm',
      );
      expect(sent, hasLength(2), reason: 'another place is another error');
    });

    test('a page load sends ten at most', () {
      for (var i = 0; i < 30; i++) {
        reporter.record(StateError('boom'), stackAt(100 + i), mechanism: 'm');
      }
      expect(sent, hasLength(WebErrorReporter.maxPerPageLoad));
      expect(WebErrorReporter.maxPerPageLoad, 10);
    });

    test('only the last screens are kept', () {
      for (var i = 0; i < 50; i++) {
        reporter.addNavigationBreadcrumb(from: '/a$i', to: '/b$i');
      }
      reporter.record(StateError('boom'), null, mechanism: 'm');
      final crumbs = (event()['breadcrumbs'] as Map)['values'] as List;
      expect(crumbs, hasLength(20));
      expect(((crumbs.last as Map)['data'] as Map)['to'], '/b49');
    });

    test('what Flutter caught carries its library; a silent error stays '
        'out', () {
      reporter
        ..recordFlutterError(
          FlutterErrorDetails(exception: StateError('quiet'), silent: true),
        )
        ..recordFlutterError(
          FlutterErrorDetails(
            exception: StateError('boom'),
            library: 'widgets library',
          ),
        );
      expect(sent, hasLength(1));
      expect((event()['contexts'] as Map)['flutter_error_details'], {
        'library': 'widgets library',
      });
      expect((exception()['mechanism'] as Map)['type'], 'FlutterError');
    });

    test('a report that fails never throws, nor stops the next one', () {
      var tries = 0;
      final failing = build(
        send: (_, _) {
          tries++;
          throw StateError('no network');
        },
      );
      failing.record(StateError('one'), null, mechanism: 'm');
      failing.record(_Unprintable(), null, mechanism: 'm');
      failing.record(StateError('two'), null, mechanism: 'm');
      expect(tries, 2);
    });

    test('an error raised while reporting is not itself reported', () {
      late final WebErrorReporter loop;
      var tries = 0;
      loop = build(
        send: (_, _) {
          tries++;
          loop.record(StateError('from the report'), null, mechanism: 'm');
        },
      );
      loop.record(StateError('boom'), null, mechanism: 'm');
      expect(tries, 1);
    });
  });

  test('a renamed class is named by its kind', () {
    String name(Object e) => webErrorTypeName(e, runtimeName: 'minified:aB');
    expect(name(RangeError('x')), 'RangeError');
    expect(name(FlutterError('x')), 'FlutterError');
    expect(name(const FormatException('x')), 'FormatException');
    expect(name(Exception('x')), 'Exception');
    expect(name('text'), 'Object');
    expect(webErrorTypeName(StateError('x')), 'StateError');
  });
}

class _Unprintable implements Exception {
  @override
  String toString() => throw StateError('no text');
}
