/// Error reports from the web build to our own Sentry, without its SDK.
///
/// The web build ships from the FOSS dependency graph, where Sentry is absent
/// (docs/web-deploy.md § One FOSS build serves hosted and self-hosted), so
/// this posts Sentry's envelope format itself. It is pure Dart: the request is
/// behind `web_error_transport.dart`, the policy in `sentry_gate.dart`, the
/// hooks in `main.dart`. docs/web-platform-differences.md § Errors on the
/// web reach our Sentry through our own reporter.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

/// Where [dsn]'s project takes envelopes, its public key in the query (which
/// keeps the request free of custom headers). Null for an empty or malformed
/// DSN, and then nothing is reported.
Uri? sentryEnvelopeUrl(String dsn) {
  final uri = Uri.tryParse(dsn.trim());
  if (uri == null || !(uri.isScheme('https') || uri.isScheme('http'))) {
    return null;
  }
  final key = uri.userInfo.split(':').first;
  final path = [...uri.pathSegments.where((s) => s.isNotEmpty)];
  if (!RegExp(r'^\w+$').hasMatch(key) || uri.host.isEmpty || path.isEmpty) {
    return null;
  }
  final project = path.removeLast();
  if (int.tryParse(project) == null) return null;
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    pathSegments: [...path, 'api', project, 'envelope', ''],
    queryParameters: {'sentry_key': key, 'sentry_version': '7'},
  );
}

/// One call of a browser stack trace. [line] and [column] are the positions in
/// the built file, both counted from 1, which `tools/web_symbolicate.py` turns
/// into a Dart file and line. A WebAssembly module is one line, so there
/// [column] is the byte offset plus one.
@immutable
class WebStackFrame {
  const WebStackFrame({
    required this.file,
    this.function,
    this.line,
    this.column,
  });

  final String file;
  final String? function;
  final int? line;
  final int? column;

  Map<String, Object?> toJson() => {
    'filename': file,
    // `app:///`, Sentry's form for a file with no public address: the page's
    // own host and query stay out of the report, and Sentry tries no download.
    'abs_path': 'app:///$file',
    'function': ?function,
    'lineno': ?line,
    'colno': ?column,
    'in_app': file.startsWith('main.dart.'),
  };
}

final _wasmFrame = RegExp(r'wasm-function\[(\d+)\](?::0x([0-9a-fA-F]+))?');
final _jsPosition = RegExp(r':(\d+):(\d+)\)?$');

/// The frames of a dart2wasm or dart2js [trace] as Chromium, Firefox and
/// Safari print it, innermost first. A line that names no position is left out.
List<WebStackFrame> parseWebStackTrace(String trace) {
  final frames = <WebStackFrame>[];
  for (final raw in const LineSplitter().convert(trace)) {
    final line = raw.trim();
    final wasm = _wasmFrame.firstMatch(line);
    if (wasm != null) {
      final offset = wasm[2];
      frames.add(
        WebStackFrame(
          file: _fileName(line, 'main.dart.wasm'),
          // A release module has no names: Chromium prints one letter, the
          // module's own, in front of every function.
          function: 'wasm-function[${wasm[1]}]',
          line: offset == null ? null : 1,
          column: offset == null ? null : int.parse(offset, radix: 16) + 1,
        ),
      );
      continue;
    }
    final position = _jsPosition.firstMatch(line);
    if (position == null) continue;
    frames.add(
      WebStackFrame(
        // The hosted build runs main.dart.js from a Blob, whole
        // (tools/web_deploy/split_main_js.py): its lines are the file's own.
        file: _fileName(line, 'main.dart.js'),
        function: _functionName(line),
        line: int.parse(position[1]!),
        column: int.parse(position[2]!),
      ),
    );
  }
  return frames;
}

final _scriptUrl = RegExp(r'/([\w.-]+\.(?:m?js|wasm))(?=[?#:\s)]|$)');

String _fileName(String line, String fallback) =>
    _scriptUrl.firstMatch(line)?.group(1) ?? fallback;

/// `at name (…)` in Chromium, `name@…` in Firefox and Safari.
String? _functionName(String line) {
  final String name;
  if (line.startsWith('at ')) {
    final paren = line.indexOf(' (');
    if (paren < 0) return null;
    name = line.substring(3, paren);
  } else {
    final at = line.indexOf('@');
    if (at < 0) return null;
    name = line.substring(0, at);
  }
  return name.trim().isEmpty ? null : name.trim();
}

/// The browser and its system out of a user agent, as Sentry's `browser` and
/// `os` contexts, so the whole string need not be sent. A version the browser
/// freezes is left out (every Mac says 10.15) or says so (`>=10` is Windows 10
/// or 11).
Map<String, Map<String, String>> userAgentContexts(String userAgent) {
  String? first(String pattern) =>
      RegExp(pattern).firstMatch(userAgent)?.group(1)?.replaceAll('_', '.');
  Map<String, String>? browser;
  for (final (name, pattern) in const [
    // Before Chrome and Safari, which every one of these also claims to be.
    ('Edge', r'Edg(?:A|iOS)?/([\d.]+)'),
    ('Opera', r'OPR/([\d.]+)'),
    ('Samsung Internet', r'SamsungBrowser/([\d.]+)'),
    ('Firefox', r'(?:Firefox|FxiOS)/([\d.]+)'),
    ('Chrome', r'(?:Chrome|CriOS)/([\d.]+)'),
    ('Safari', r'Version/([\d.]+).* Safari/'),
  ]) {
    final version = first(pattern);
    if (version == null) continue;
    browser = {'name': name, 'version': version};
    break;
  }
  final Map<String, String>? os;
  if (first(r'(?:iPhone|iPad).* OS ([\d_]+)') case final v?) {
    os = {'name': 'iOS', 'version': v};
  } else if (first(r'Android ([\d.]+)') case final v?) {
    os = {'name': 'Android', 'version': v};
  } else if (userAgent.contains('Windows NT')) {
    os = {
      'name': 'Windows',
      if (userAgent.contains('Windows NT 10.')) 'version': '>=10',
    };
  } else if (userAgent.contains('Mac OS X')) {
    os = {'name': 'macOS'};
  } else if (userAgent.contains('CrOS')) {
    os = {'name': 'Chrome OS'};
  } else if (userAgent.contains('Linux')) {
    os = {'name': 'Linux'};
  } else {
    os = null;
  }
  return {'browser': ?browser, 'os': ?os};
}

/// Sends uncaught errors, one Sentry event each: the exception, its stack, the
/// app version, the browser, and the last screens as route patterns. Nothing
/// names the user, their company or their address.
///
/// It is called from the error handlers, so nothing here throws, and one page
/// load sends at most [maxPerPageLoad] events, never the same error twice: a
/// widget that fails on every frame is one report.
class WebErrorReporter {
  WebErrorReporter({
    required Uri url,
    required String release,
    required String renderer,
    required String userAgent,
    required bool Function() shouldSend,
    required String Function(String) redact,
    required void Function(Uri url, String envelope) send,
    DateTime Function()? now,
  }) : _url = url,
       _release = release,
       _renderer = renderer,
       _userAgent = userAgent,
       _shouldSend = shouldSend,
       _redact = redact,
       _send = send,
       _now = now ?? DateTime.now;

  static const int maxPerPageLoad = 10;
  static const int _maxBreadcrumbs = 20;
  static const int _maxFrames = 50;
  static const int _maxText = 2000;

  final Uri _url;
  final String _release;
  final String _renderer;
  final String _userAgent;
  final bool Function() _shouldSend;
  final String Function(String) _redact;
  final void Function(Uri url, String envelope) _send;
  final DateTime Function() _now;

  final List<Map<String, Object?>> _breadcrumbs = [];
  final Set<String> _seen = {};
  String _route = '';
  bool _busy = false;

  /// A screen change, as route patterns (`RouteBreadcrumbs`), never locations.
  void addNavigationBreadcrumb({required String from, required String to}) {
    _route = to;
    if (_breadcrumbs.length == _maxBreadcrumbs) _breadcrumbs.removeAt(0);
    _breadcrumbs.add({
      'type': 'navigation',
      'category': 'navigation',
      'timestamp': _timestamp(),
      'data': {'from': from, 'to': to},
    });
  }

  /// Reports what Flutter caught, but for the errors it marks silent, which
  /// the native SDK leaves out too.
  void recordFlutterError(FlutterErrorDetails details) {
    if (details.silent) return;
    record(
      details.exception,
      details.stack,
      mechanism: 'FlutterError',
      library: details.library,
    );
  }

  /// Reports [error] if the policy allows it now. [mechanism] says which
  /// handler caught it.
  void record(
    Object error,
    StackTrace? stack, {
    required String mechanism,
    String? library,
  }) {
    // An error raised while reporting one is not itself reported.
    if (_busy || _seen.length >= maxPerPageLoad) return;
    _busy = true;
    try {
      if (!_shouldSend()) return;
      final type = webErrorTypeName(error);
      final value = _scrub('$error');
      final trace = stack?.toString() ?? '';
      final frames = parseWebStackTrace(trace).take(_maxFrames).toList();
      // Digits aside, so a message that counts is still one error.
      final key = [
        type,
        value.replaceAll(RegExp(r'\d+'), '#'),
        for (final f in frames.take(5)) '${f.function}:${f.line}:${f.column}',
      ].join('\n');
      if (!_seen.add(key)) return;
      final id = const Uuid().v4().replaceAll('-', '');
      final event = <String, Object?>{
        'event_id': id,
        'timestamp': _timestamp(),
        // Not `javascript`, for which Sentry fills in the sender's IP address.
        'platform': 'other',
        'level': 'fatal',
        'environment': 'production',
        'release': _release,
        'dist': _release,
        if (_route.isNotEmpty) 'transaction': _route,
        'sdk': {
          'name': 'invoiceninja.web',
          'version': _release,
          'settings': {'infer_ip': 'never'},
        },
        // No id, and an empty place, so none is worked out from the address.
        'user': {'ip_address': null, 'geo': <String, Object?>{}},
        'tags': {'renderer': _renderer},
        'contexts': {
          ...userAgentContexts(_userAgent),
          if (library != null) 'flutter_error_details': {'library': library},
        },
        'exception': {
          'values': [
            {
              'type': type,
              'value': value,
              'mechanism': {'type': mechanism, 'handled': false},
              // Sentry reads the innermost call last.
              if (frames.isNotEmpty)
                'stacktrace': {
                  'frames': [for (final f in frames.reversed) f.toJson()],
                },
            },
          ],
        },
        // A format we can't read is still worth having.
        if (frames.isEmpty && trace.isNotEmpty)
          'extra': {'stack': _scrub(trace)},
        'breadcrumbs': {'values': _breadcrumbs},
      };
      _send(
        _url,
        '${jsonEncode({'event_id': id, 'sent_at': _timestamp()})}\n'
        '${jsonEncode({'type': 'event'})}\n'
        '${jsonEncode(event)}\n',
      );
    } catch (_) {
      // Reporting is the last thing that may break the app.
    } finally {
      _busy = false;
    }
  }

  String _timestamp() => _now().toUtc().toIso8601String();

  /// [redact], and every URL without its query and fragment: a failed request
  /// names its whole address, search text included.
  String _scrub(String text) {
    final scrubbed = _redact(text).replaceAllMapped(_urlTail, (m) => m[1]!);
    return scrubbed.length <= _maxText
        ? scrubbed
        : '${scrubbed.substring(0, _maxText)}…';
  }

  static final _urlTail = RegExp(r'''(https?://[^\s?#"'<>]*)[?#][^\s"'<>]*''');
}

/// The class of [error]. A release web build renames its classes, differently
/// in every build, so the common ones are asked for by type.
@visibleForTesting
String webErrorTypeName(Object error, {String? runtimeName}) {
  final name = runtimeName ?? '${error.runtimeType}';
  if (!name.contains('minified:')) return name;
  return switch (error) {
    FlutterError() => 'FlutterError',
    StateError() => 'StateError',
    RangeError() => 'RangeError',
    ArgumentError() => 'ArgumentError',
    TypeError() => 'TypeError',
    UnsupportedError() => 'UnsupportedError',
    ConcurrentModificationError() => 'ConcurrentModificationError',
    AssertionError() => 'AssertionError',
    NoSuchMethodError() => 'NoSuchMethodError',
    StackOverflowError() => 'StackOverflowError',
    OutOfMemoryError() => 'OutOfMemoryError',
    FormatException() => 'FormatException',
    Error() => 'Error',
    Exception() => 'Exception',
    _ => 'Object',
  };
}
