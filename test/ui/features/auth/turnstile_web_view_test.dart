import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/ui/features/auth/widgets/turnstile_check.dart';

class _Platform extends WebViewPlatform {
  final controllers = <_Controller>[];

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final controller = _Controller(params);
    controllers.add(controller);
    return controller;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _Delegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _View(params);
}

class _Controller extends PlatformWebViewController {
  _Controller(super.params) : super.implementation();

  int loads = 0;
  final scripts = <String>[];
  late JavaScriptChannelParams page;
  late _Delegate delegate;

  void say(String message) =>
      page.onMessageReceived(JavaScriptMessage(message: message));

  @override
  Future<void> loadRequest(LoadRequestParams params) async => loads++;

  @override
  Future<void> runJavaScript(String javaScript) async =>
      scripts.add(javaScript);

  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async =>
      page = params;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> setBackgroundColor(Color color) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async => delegate = handler as _Delegate;
}

class _Delegate extends PlatformNavigationDelegate {
  _Delegate(super.params) : super.implementation();

  late WebResourceErrorCallback onError;

  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async =>
      onError = callback;
}

class _View extends PlatformWebViewWidget {
  _View(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

/// The check's web view (docs/signup-turnstile.md), as a phone or a Mac
/// drives it.
void main() {
  late WebViewPlatform? previous;
  late _Platform platform;

  setUp(() {
    previous = WebViewPlatform.instance;
    WebViewPlatform.instance = platform = _Platform();
  });
  tearDown(() {
    if (previous != null) WebViewPlatform.instance = previous!;
  });

  Future<void> show(WidgetTester tester, TurnstileController c, Key key) =>
      tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          home: TurnstileCheck(key: key, controller: c),
        ),
      );

  testWidgets('a page whose process the system ended is loaded again', (
    tester,
  ) async {
    final c = TurnstileController();
    addTearDown(c.dispose);
    await show(tester, c, const Key('a'));
    final web = platform.controllers.single;
    expect(web.loads, 1);
    web
      ..say('ready')
      ..say('token:one');
    expect(c.token, 'one');

    // A page that is alive is asked for another check where it is.
    c.reset();
    await tester.pump();
    expect(web.scripts, ['resetTurnstile()']);
    expect(web.loads, 1);
    web.say('token:two');

    web.delegate.onError(
      const WebResourceError(
        errorCode: 2,
        description: 'The web content process was terminated.',
        isForMainFrame: true,
      ),
    );
    expect(c.token, isNull);
    expect(c.state, TurnstileState.failed);

    c.reset();
    await tester.pump();
    expect(web.loads, 2);
    expect(web.scripts, hasLength(1));
    web
      ..say('ready')
      ..say('token:three');
    expect(c.token, 'three');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a check that was replaced says nothing more', (tester) async {
    final c = TurnstileController();
    addTearDown(c.dispose);
    await show(tester, c, const Key('a'));
    await show(tester, c, const Key('b'));
    final [old, now] = platform.controllers;
    now
      ..say('ready')
      ..say('token:good');
    old.say('expired');
    expect(c.token, 'good');
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
