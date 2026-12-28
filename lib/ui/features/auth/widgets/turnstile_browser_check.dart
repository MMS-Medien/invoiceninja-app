import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/auth/widgets/turnstile_check.dart';

final _log = Logger('TurnstileBrowserCheck');

/// Whether the check can run in the browser instead: Linux, which has no web
/// view the app ships, and a Windows without WebView2's runtime. Not macOS,
/// whose sandbox lets the app listen on no port, nor a phone; both always have
/// a web view.
bool get turnstileBrowserCheckAvailable =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows);

/// Takes the token the check in the browser gives, on this computer alone: it
/// listens on the loopback address, at a port the system picks, for one
/// request carrying the [state] only this check knows
/// (docs/signup-turnstile.md).
class TurnstileBrowserListener {
  TurnstileBrowserListener._(this._server, this.state, this._donePage) {
    _server.listen(
      _answer,
      onError: (Object e) => _log.info('Browser check listener: $e'),
    );
  }

  static Future<TurnstileBrowserListener> start({
    required String title,
    required String message,
  }) async {
    final random = Random.secure();
    final state = base64Url
        .encode([for (var i = 0; i < 24; i++) random.nextInt(256)])
        .replaceAll('=', '');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return TurnstileBrowserListener._(server, state, _page(title, message));
  }

  /// Cloudflare's longest token.
  static const _maxToken = 2048;

  final HttpServer _server;
  final String state;
  final String _donePage;
  final _token = Completer<String>();

  int get port => _server.port;
  Future<String> get token => _token.future;

  Future<void> _answer(HttpRequest request) async {
    final query = request.uri.queryParameters;
    final token = query['token'] ?? '';
    final ours =
        request.method == 'GET' &&
        request.uri.path == '/' &&
        query['state'] == state &&
        token.isNotEmpty &&
        token.length <= _maxToken;
    final response = request.response;
    try {
      response.headers
        ..set(HttpHeaders.cacheControlHeader, 'no-store')
        ..set('Referrer-Policy', 'no-referrer')
        ..contentType = ContentType.html;
      if (ours) {
        response.write(_donePage);
      } else {
        response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    } catch (e) {
      _log.info('Browser check answer: $e');
    }
    if (ours && !_token.isCompleted) _token.complete(token);
  }

  Future<void> close() => _server.close(force: true);

  static String _page(String title, String message) {
    const escape = HtmlEscape();
    // Off the address bar: a token is good once, but it is no one's to copy.
    return '<!doctype html><html dir="auto"><head><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<meta name="color-scheme" content="light dark">'
        '<title>${escape.convert(title)}</title>'
        '<style>body{font:16px system-ui,sans-serif;display:grid;'
        'place-items:center;min-height:100vh;margin:0;padding:0 24px;'
        'box-sizing:border-box;text-align:center}</style></head>'
        '<body><p>${escape.convert(message)}</p>'
        '<script>history.replaceState(null,"","/")</script></body></html>';
  }
}

/// Offers Cloudflare's check in the browser. Resolves to its token, or null
/// when the user cancelled or it could not be offered (said already).
Future<String?> showTurnstileBrowserCheck(
  BuildContext context, {
  @visibleForTesting Future<bool> Function(Uri uri) open = launchExternalUri,
}) async {
  final toasts = Notify.capture(context);
  final failed = context.tr('cloudflare_check_failed');
  final TurnstileBrowserListener listener;
  try {
    listener = await TurnstileBrowserListener.start(
      title: 'Invoice Ninja',
      message: context.tr('turnstile_browser_done'),
    );
  } catch (e) {
    _log.warning('No port for the check in the browser: $e');
    toasts?.error(failed);
    return null;
  }
  try {
    if (!context.mounted) return null;
    return await showDialog<String>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      barrierDismissible: false,
      builder: (_) => _BrowserCheckDialog(listener: listener, open: open),
    );
  } finally {
    // Not awaited: the browser may still be reading its last page.
    unawaited(Future<void>.delayed(const Duration(seconds: 2), listener.close));
  }
}

class _BrowserCheckDialog extends StatefulWidget {
  const _BrowserCheckDialog({required this.listener, required this.open});

  final TurnstileBrowserListener listener;
  final Future<bool> Function(Uri uri) open;

  @override
  State<_BrowserCheckDialog> createState() => _BrowserCheckDialogState();
}

class _BrowserCheckDialogState extends State<_BrowserCheckDialog> {
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.listener.token.then((token) {
        if (mounted) Navigator.of(context).pop(token);
      }),
    );
  }

  Future<void> _open() async {
    final toasts = Notify.capture(context);
    final failed = context.tr('failed_to_open_url');
    final dark = Theme.of(context).brightness == Brightness.dark;
    final uri = Uri.parse(kTurnstilePage).replace(
      queryParameters: {
        'port': '${widget.listener.port}',
        'state': widget.listener.state,
        'theme': dark ? 'dark' : 'light',
        'lang': Localizations.localeOf(context).toLanguageTag(),
      },
    );
    final opened = await widget.open(uri);
    if (!opened) toasts?.error(failed);
    if (mounted) setState(() => _waiting = opened);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.tr('cloudflare_check_title')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Row(
          children: [
            Expanded(child: Text(context.tr('turnstile_browser_help'))),
            if (_waiting) ...[
              SizedBox(width: InSpacing.lg(context)),
              const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('cancel')),
        ),
        PrimaryDialogAction(
          buttonKey: const ValueKey('turnstile_open_browser'),
          label: context.tr('open_in_browser'),
          onPressed: _open,
        ),
      ],
    );
  }
}
