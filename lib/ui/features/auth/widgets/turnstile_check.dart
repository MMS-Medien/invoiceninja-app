import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_windows/webview_flutter_windows.dart';

import 'package:admin/data/services/api_exception.dart';
import 'package:admin/ui/core/widgets/windows_web_view.dart';
import 'package:admin/ui/features/auth/widgets/turnstile_check_web.dart'
    if (dart.library.io) 'package:admin/ui/features/auth/widgets/turnstile_check_io.dart'
    as platform;

final _log = Logger('Turnstile');

/// Cloudflare's site key for Invoice Ninja's signups, React's
/// (`VITE_CLOUDFLARE_SITE_ID`). Not a secret: every page that shows the check
/// carries it.
const String kTurnstileSiteKey = '0x4AAAAAAAO8cuP69uruzdUz';

/// The page the native apps show the check on: on a host the site key allows,
/// as a page loaded from a string has none on Windows (`web/turnstile.html`).
/// Without `.html`: the hosted site's Worker answers that with a redirect here.
const String kTurnstilePage = 'https://admin.invoicing.co/turnstile';

/// Forces [turnstileAvailable] in a test: the web smoke test runs in a real
/// browser, which would load Cloudflare's script and wait on its answer.
@visibleForTesting
bool? debugTurnstileAvailable;

/// Whether this device can show Cloudflare's Turnstile: a web view on iOS,
/// Android, macOS and Windows, or the page itself on the web. Not Linux, which
/// has no web view the app ships, so email signup goes to the browser there
/// (docs/signup-turnstile.md).
bool get turnstileAvailable {
  if (debugTurnstileAvailable case final forced?) return forced;
  if (kIsWeb) return true;
  if (isWindowsWebView) return true;
  return defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.macOS;
}

/// Whether the server turned a request away for its Turnstile token: none
/// sent (a 422 keyed by the field), or one Cloudflare refused.
bool isTurnstileRefusal(ApiException e) => switch (e) {
  ValidationException(:final fieldErrors) =>
    fieldErrors.containsKey('cf-turnstile') ||
        fieldErrors.containsKey('cf-turnstile-response'),
  ServerException(statusCode: 400, :final message) =>
    message.trim().toLowerCase() == 'captcha failed',
  _ => false,
};

/// Where the check stands.
enum TurnstileState {
  /// Running, out of sight; most people are never asked anything.
  checking,

  /// It wants the person to do something, so it shows.
  asking,

  /// A token, waiting for the request to take it.
  passed,

  /// It could not run, or would not pass.
  failed,
}

/// The check a signup, a login and a password reset carry
/// (docs/signup-turnstile.md): a token, once Cloudflare has one, and a fresh
/// one after each try.
class TurnstileController extends ChangeNotifier {
  TurnstileState _state = TurnstileState.checking;
  TurnstileState get state => _state;

  String? _token;

  /// The token to send, or null.
  String? get token => _token;

  /// Why it failed, Cloudflare's code.
  String? _error;
  String? get error => _error;

  VoidCallback? _reset;
  bool _disposed = false;

  /// What the page said.
  @visibleForTesting
  void handle(String message) {
    if (_disposed) return;
    if (message.startsWith('token:')) {
      _token = message.substring(6);
      _error = null;
      _state = TurnstileState.passed;
    } else if (message == 'expired') {
      _token = null;
      _state = TurnstileState.checking;
    } else if (message.startsWith('error:')) {
      _token = null;
      _error = message.substring(6);
      _state = TurnstileState.failed;
      _log.info('Turnstile failed: $_error');
    } else if (message == 'interactive') {
      _state = TurnstileState.asking;
    } else {
      return;
    }
    notifyListeners();
  }

  /// The token, as soon as there is one, or null if the check fails or
  /// [timeout] passes first. While Cloudflare is asking the person something
  /// it waits for the answer, for [askingTimeout] more, or however long
  /// without one.
  Future<String?> waitForToken({
    Duration timeout = const Duration(seconds: 15),
    Duration? askingTimeout,
  }) async {
    bool settled() => _token != null || _state == TurnstileState.failed;
    if (settled()) return _token;
    final done = Completer<String?>();
    void listen() {
      if (!done.isCompleted && settled()) done.complete(_token);
    }

    addListener(listen);
    void giveUp() {
      if (!done.isCompleted) done.complete(null);
    }

    late Timer timer;
    timer = Timer(timeout, () {
      if (_state != TurnstileState.asking) {
        giveUp();
      } else if (askingTimeout != null) {
        timer = Timer(askingTimeout, giveUp);
      }
    });
    try {
      return await done.future;
    } finally {
      timer.cancel();
      removeListener(listen);
    }
  }

  /// A token goes with one request only: another is asked for, after one the
  /// server took or refused, or a check that failed. Where there is nothing to
  /// ask again (no web view) a failed check stays failed, so the next try is
  /// not held up waiting for it.
  void reset() {
    if (_noView) return;
    _token = null;
    _error = null;
    _state = TurnstileState.checking;
    _reset?.call();
    notifyListeners();
  }

  /// This device turned out to have no web view to run the check in.
  bool _noView = false;

  /// The view showing the check. Moving between two forms mounts the next one
  /// before the last is gone, so only the current one's word counts.
  Object? _view;

  void _said(Object view, String message) {
    if (view == _view) handle(message);
  }

  void _fail(Object view, String error, {bool noView = false}) {
    if (view != _view) return;
    _noView = noView;
    handle('error:$error');
  }

  /// A view that shows the check is up, starting it from nothing: a token from
  /// a view that is gone may have expired unseen.
  void _attach(Object view, VoidCallback reset) {
    _view = view;
    _reset = reset;
    _noView = false;
    _token = null;
    _error = null;
    _state = TurnstileState.checking;
  }

  void _detach(Object view) {
    if (view != _view) return;
    _view = null;
    _reset = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _reset = null;
    super.dispose();
  }
}

/// The tokens one form's requests carry: [controller]'s, or one the check in
/// the browser gave where the app has no web view (null [controller], Linux).
class TurnstileTokens {
  TurnstileTokens(this.controller);

  /// For a form of its own, on whatever this device has.
  TurnstileTokens.forDevice()
    : controller = turnstileAvailable ? TurnstileController() : null;

  final TurnstileController? controller;
  String? _fromBrowser;

  /// Takes a token the check in the browser gave, for the next request alone.
  void useBrowserToken(String token) => _fromBrowser = token;

  /// The token for the request about to be sent, or null: the server is the
  /// gate, so a check that could not run stops nothing here.
  Future<String?> take() async {
    final fromBrowser = _fromBrowser;
    _fromBrowser = null;
    if (fromBrowser != null) return fromBrowser;
    return controller?.waitForToken(
      // It started when the form opened, but a password manager can fill the
      // form at once, and a cold web view took over 10 s on Android.
      timeout: const Duration(seconds: 20),
      askingTimeout: const Duration(minutes: 2),
    );
  }

  /// A token goes with one request, taken or refused.
  void spend() => controller?.reset();

  void dispose() => controller?.dispose();
}

/// What to say when the server refused a request over its token: a title and a
/// detail key. [sent] is the token it carried, if any.
({String key, String detail}) turnstileRefusalText(String? sent) => (
  key: 'cloudflare_check_title',
  detail: sent == null
      ? 'cloudflare_check_failed'
      : 'cloudflare_challenge_hosted',
);

/// Cloudflare's Turnstile, on the signup and login forms: out of sight while it checks,
/// and Cloudflare's own box when it asks something. It sends what happens to
/// [controller].
class TurnstileCheck extends StatefulWidget {
  const TurnstileCheck({
    required this.controller,
    this.compact = false,
    super.key,
  });

  final TurnstileController controller;

  /// Cloudflare's small box, for a dialog: the normal one is wider than a
  /// phone's dialog has room for.
  final bool compact;

  @override
  State<TurnstileCheck> createState() => _TurnstileCheckState();
}

class _TurnstileCheckState extends State<TurnstileCheck> {
  WebViewController? _flutter;
  WebviewController? _windows;
  StreamSubscription<dynamic>? _messages;
  bool _released = false;

  String get _url {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final lang = Localizations.localeOf(context).toLanguageTag();
    return Uri.parse(kTurnstilePage)
        .replace(
          queryParameters: {
            'theme': dark ? 'dark' : 'light',
            'lang': lang,
            if (widget.compact) 'size': 'compact',
          },
        )
        .toString();
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onState);
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    widget.controller._attach(this, () {});
    if (kIsWeb) {
      widget.controller._attach(
        this,
        platform.renderTurnstile(
          siteKey: kTurnstileSiteKey,
          dark: Theme.of(context).brightness == Brightness.dark,
          compact: widget.compact,
          onMessage: (m) => widget.controller._said(this, m),
        ),
      );
    } else if (isWindowsWebView) {
      unawaited(_startWindows(_url));
    } else if (turnstileAvailable) {
      _startFlutter(_url);
    }
  }

  bool _wasAsking = false;

  void _onState() {
    if (!mounted) return;
    setState(() {});
    final asking = widget.controller.state == TurnstileState.asking;
    if (asking && !_wasAsking) {
      // It opens under the fields, where a phone's keyboard may cover it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(Scrollable.ensureVisible(context));
      });
    }
    _wasAsking = asking;
  }

  /// What the page said, over either bridge. Until it has said `ready` it has
  /// no check to reset, so asking again loads it again. So does a page that
  /// failed since: the system ends a web view's process while the user is in
  /// their password manager, and nothing runs in it after that.
  bool _ready = false;

  void _onPage(String message) {
    if (message == 'ready') _ready = true;
    widget.controller._said(this, message);
  }

  /// A page that went away under the script is no reason to report an error.
  Future<void> _again(Future<void> Function() run) async {
    try {
      await run();
    } catch (e) {
      _log.info('Turnstile could not start again: $e');
      _ready = false;
      if (!_released) widget.controller._fail(this, 'webview');
    }
  }

  void _startFlutter(String url) {
    final WebViewController controller;
    try {
      controller = WebViewController();
    } on Object catch (e) {
      // No web view plugin (a widget test): the check cannot run.
      _log.info('Turnstile has no web view: $e');
      widget.controller._fail(this, 'webview', noView: true);
      return;
    }
    final uri = Uri.parse(url);
    widget.controller._attach(
      this,
      () => unawaited(
        _again(
          () => _ready
              ? controller.runJavaScript('resetTurnstile()')
              : controller.loadRequest(uri),
        ),
      ),
    );
    controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'Turnstile',
        onMessageReceived: (m) => _onPage(m.message),
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onWebResourceError: (e) {
            if (e.isForMainFrame ?? true) {
              _ready = false;
              widget.controller._fail(this, 'network');
            }
          },
        ),
      );
    if (defaultTargetPlatform != TargetPlatform.macOS) {
      controller.setBackgroundColor(Colors.transparent);
    }
    unawaited(_again(() => controller.loadRequest(uri)));
    _flutter = controller;
  }

  Future<void> _startWindows(String url) async {
    final controller = await startWindowsWebView();
    if (controller == null) {
      if (!_released) widget.controller._fail(this, 'webview', noView: true);
      return;
    }
    if (!mounted || _released) {
      unawaited(disposeWindowsWebView(controller));
      return;
    }
    _windows = controller;
    _messages = controller.webMessage.listen((m) {
      if (m is String) _onPage(m);
    });
    widget.controller._attach(
      this,
      () => unawaited(
        _again(
          () => _ready
              ? controller.executeScript('resetTurnstile()')
              : controller.loadUrl(url),
        ),
      ),
    );
    try {
      await controller.setBackgroundColor(Colors.transparent);
      await controller.loadUrl(url);
    } catch (e) {
      if (!_released) widget.controller._fail(this, 'webview');
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _released = true;
    widget.controller.removeListener(_onState);
    widget.controller._detach(this);
    unawaited(_messages?.cancel());
    if (_windows case final windows?) unawaited(disposeWindowsWebView(windows));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final asking = widget.controller.state == TurnstileState.asking;
    final Widget view = switch ((_flutter, _windows)) {
      (final flutter?, _) => WebViewWidget(controller: flutter),
      (_, final windows?) => Webview(windows),
      _ when kIsWeb => platform.turnstileView(),
      _ => const SizedBox.shrink(),
    };
    // Cloudflare's box is 300 × 65, or 150 × 140 when compact. Out of sight it is still laid out, at one
    // pixel: a web view of no size may run nothing.
    return AnimatedSize(
      duration: const Duration(milliseconds: 150),
      child: SizedBox(
        height: asking ? (widget.compact ? 148 : 72) : 1,
        width: widget.compact ? 160 : 320,
        child: Opacity(opacity: asking ? 1 : 0, child: view),
      ),
    );
  }
}
