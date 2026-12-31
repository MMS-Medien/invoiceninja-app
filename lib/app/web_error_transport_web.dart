import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Web half of the [web_error_transport] seam: posts [envelope] and forgets
/// it. A string body goes as `text/plain`, so the request needs no CORS
/// preflight. A failure (offline, a content blocker) is dropped here: it must
/// never reach the error handlers that asked for the report.
void postWebErrorReport(Uri url, String envelope) {
  try {
    unawaited(
      web.window
          .fetch(
            '$url'.toJS,
            web.RequestInit(
              method: 'POST',
              body: envelope.toJS,
              // The page may be going away.
              keepalive: true,
              credentials: 'omit',
              referrerPolicy: 'strict-origin',
            ),
          )
          .toDart
          .then<void>((_) {}, onError: (_) {}),
    );
  } catch (_) {}
}

@JS('Error')
external _JsErrorClass get _errorClass;

extension type _JsErrorClass(JSObject _) implements JSObject {
  external set stackTraceLimit(int value);
}

/// Chromium keeps ten frames of a stack, and the first of them are Dart's own
/// throw helpers and Flutter. Fifty is what Sentry's browser SDK sets.
void deepenWebStackTraces() {
  try {
    _errorClass.stackTraceLimit = 50;
  } catch (_) {}
}
