import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/auth_service.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/auth/view_models/login_view_model.dart';
import 'package:admin/ui/features/auth/views/login_screen.dart';
import 'package:admin/ui/features/auth/widgets/turnstile_check.dart';

import '../../../_localization_helper.dart';

/// The Turnstile token on a login and a password reset
/// (docs/signup-turnstile.md): waited for on the hosted service only, never a
/// reason not to ask the server, spent by each request, and got in the browser
/// where the app has no web view.

const _missing = ValidationException('The given data was invalid.', {
  'cf-turnstile': ['The cf-turnstile field is required.'],
});

class _FakeAuth implements AuthRepository {
  /// What each request carried: `login:tok`, `recover:null`.
  final sent = <String>[];

  /// Thrown in turn, one for each request; then none.
  final answers = <Object>[];

  Future<void> _answer(String kind, String? token) async {
    sent.add('$kind:$token');
    if (answers.isNotEmpty) throw answers.removeAt(0);
  }

  @override
  Future<LoginPrecheck?> precheckLogin({
    required String baseUrl,
    required bool isHosted,
    required String email,
  }) async => LoginPrecheck(methods: methods, secretRequired: false);

  Set<String> methods = {'password'};

  @override
  Future<void> login({
    required String baseUrl,
    required bool isHosted,
    required String email,
    required String password,
    String? oneTimePassword,
    String? secret,
    String? turnstileToken,
  }) => _answer('login', turnstileToken);

  @override
  Future<void> recoverPassword({
    required String baseUrl,
    required bool isHosted,
    required String email,
    String? secret,
    String? turnstileToken,
  }) => _answer('recover', turnstileToken);

  @override
  Future<String?> sendTwoFactorResetCode({
    required String baseUrl,
    required bool isHosted,
    required String email,
    String? turnstileToken,
  }) async {
    await _answer('sms', turnstileToken);
    return null;
  }

  @override
  Future<String?> confirmTwoFactorReset({
    required String baseUrl,
    required bool isHosted,
    required String email,
    required String code,
    String? turnstileToken,
  }) async {
    await _answer('confirm', turnstileToken);
    return null;
  }

  @override
  bool get isAuthenticated => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeServices implements Services {
  _FakeServices(this.auth);
  @override
  final AuthRepository auth;
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

void main() {
  group('LoginViewModel', () {
    late _FakeAuth auth;
    late TurnstileController check;

    setUp(() {
      auth = _FakeAuth();
      check = TurnstileController();
    });

    LoginViewModel hosted({TurnstileController? turnstile}) =>
        LoginViewModel(auth: auth, turnstile: turnstile ?? check)
          ..setEmail('a@b.test')
          ..setPassword('pw');

    test('a login waits for the token, sends it, then spends it', () async {
      final vm = hosted();
      final attempt = vm.submit();
      await Future<void>.delayed(Duration.zero);
      expect(auth.sent, isEmpty, reason: 'nothing is sent before the token');
      expect(vm.busyAction, LoginAction.login);
      check.handle('token:abc');
      expect(await attempt, isTrue);
      expect(auth.sent, ['login:abc']);
      expect(check.token, isNull, reason: 'a token goes with one request');
    });

    test('a password reset carries its own, not the login\'s', () async {
      final vm = hosted();
      check.handle('token:one');
      expect(await vm.recover(), isTrue);
      check.handle('token:two');
      expect(await vm.submit(), isTrue);
      expect(auth.sent, ['recover:one', 'login:two']);
    });

    test('a check that could not run still asks the server', () async {
      check.handle('error:network');
      expect(await hosted().submit(), isTrue);
      expect(auth.sent, ['login:null']);
    });

    test('a self-hosted server is never waited for nor sent one', () async {
      check.handle('token:abc');
      final vm = hosted()
        ..setHosted(false)
        ..setUrlOverride('https://ninja.example.com');
      expect(vm.usesTurnstile, isFalse);
      expect(await vm.submit(), isTrue);
      expect(auth.sent, ['login:null']);
      expect(check.token, 'abc', reason: 'untouched');
    });

    test('the hosted service typed under Self-hosted is still hosted', () {
      final vm = hosted()
        ..setHosted(false)
        ..setUrlOverride('https://invoicing.co');
      expect(vm.usesTurnstile, isTrue);
    });

    test('no token where the server wants one is said in plain words, and '
        'offers the browser', () async {
      auth.answers.add(_missing);
      check.handle('error:network');
      final vm = hosted();
      expect(await vm.submit(), isFalse);
      expect(vm.errorKey, 'cloudflare_check_title');
      expect(vm.errorDetailKey, 'cloudflare_check_failed');
      expect(vm.turnstileMissing, isTrue);

      vm.useTurnstileToken('browser');
      expect(await vm.submit(), isTrue);
      expect(vm.turnstileMissing, isFalse);
      check.handle('error:network');
      expect(await vm.submit(), isTrue);
      expect(auth.sent, [
        'login:null',
        'login:browser',
        'login:null',
      ], reason: 'the browser\'s token goes with one request too');
    });

    test('a token Cloudflare refused does not offer the browser', () async {
      auth.answers.add(const ServerException(400, 'Captcha Failed'));
      check.handle('token:old');
      final vm = hosted();
      expect(await vm.recover(), isFalse);
      expect(vm.errorKey, 'cloudflare_check_title');
      expect(vm.errorDetailKey, 'cloudflare_challenge_hosted');
      expect(vm.turnstileMissing, isFalse);
    });

    test('a wrong password is still the server\'s own words', () async {
      auth.answers.add(const ServerException(400, 'Invalid credentials'));
      check.handle('token:abc');
      final vm = hosted();
      expect(await vm.submit(), isFalse);
      expect(vm.errorMessage, 'Invalid credentials');
      expect(vm.turnstileMissing, isFalse);
    });

    test('the texted-code reset uses its dialog\'s own check', () async {
      final vm = hosted();
      check.handle('token:form');
      final dialog = TurnstileTokens(TurnstileController());
      dialog.controller!.handle('token:one');
      expect(
        (await vm.sendTwoFactorResetCode('a@b.test', tokens: dialog)).ok,
        isTrue,
      );
      expect(dialog.controller!.token, isNull, reason: 'spent');
      dialog.controller!.handle('token:two');
      auth.answers.add(const ServerException(400, 'Captcha Failed'));
      final refused = await vm.confirmTwoFactorReset(
        'a@b.test',
        '123456',
        tokens: dialog,
      );
      expect(auth.sent, ['sms:one', 'confirm:two']);
      expect(refused.errorKey, 'cloudflare_check_title');
      expect(refused.turnstileMissing, isFalse);
      expect(check.token, 'form', reason: 'the form\'s own is untouched');
    });

    test('a texted code refused for no token offers the browser', () async {
      final tokens = TurnstileTokens(null);
      auth.answers.add(_missing);
      final vm = hosted();
      final result = await vm.sendTwoFactorResetCode('a', tokens: tokens);
      expect(result.turnstileMissing, isTrue);
      tokens.useBrowserToken('browser');
      expect((await vm.sendTwoFactorResetCode('a', tokens: tokens)).ok, isTrue);
      expect(auth.sent, ['sms:null', 'sms:browser']);
    });

    test('leaving the screen while it waits sends nothing', () async {
      final vm = hosted();
      final attempt = vm.submit();
      await Future<void>.delayed(Duration.zero);
      vm.dispose();
      check.handle('token:late');
      expect(await attempt, isFalse);
      expect(auth.sent, isEmpty);
    });
  });

  testWidgets('a check moved to another form belongs to the new one', (
    tester,
  ) async {
    final check = TurnstileController();
    Widget at(String place) => MaterialApp(
      theme: buildInTheme(InTheme.light),
      home: TurnstileCheck(key: ValueKey(place), controller: check),
    );
    await tester.pumpWidget(at('first'));
    check.handle('token:old');
    await tester.pumpWidget(at('second'));
    expect(check.token, isNull, reason: 'it may have expired unseen');
    expect(check.state, TurnstileState.failed, reason: 'no web view in tests');
    await tester.pumpWidget(const SizedBox());
    check.dispose();
  });

  test('a question no one answers ends the wait', () async {
    final check = TurnstileController()..handle('interactive');
    expect(
      await check.waitForToken(
        timeout: const Duration(milliseconds: 5),
        askingTimeout: const Duration(milliseconds: 5),
      ),
      isNull,
    );
  });

  group('LoginScreen', () {
    late ToastController toasts;

    Future<_FakeAuth> pumpPassword(
      WidgetTester tester, {
      Set<String> methods = const {'password'},
    }) async {
      final auth = _FakeAuth()..methods = methods;
      toasts = ToastController();
      addTearDown(toasts.clearAll);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            Provider<Services>.value(value: _FakeServices(auth)),
            ChangeNotifierProvider<ToastController>.value(value: toasts),
          ],
          child: MaterialApp(
            theme: buildInTheme(InTheme.light),
            localizationsDelegates: kTestLocalizationsDelegates,
            supportedLocales: kTestSupportedLocales,
            home: const LoginScreen(),
          ),
        ),
      );
      await tester.pump();
      tester.takeException(); // the logo image's asset load
      expect(find.byType(TurnstileCheck), findsNothing, reason: 'step 1');
      await tester.enterText(
        find.descendant(
          of: find.byKey(const ValueKey('login_email')),
          matching: find.byType(TextField),
        ),
        'a@b.com',
      );
      await tester.tap(find.byKey(const ValueKey('login_continue')));
      await tester.pumpAndSettle();
      return auth;
    }

    testWidgets('the check runs on the password step', (tester) async {
      final auth = await pumpPassword(tester);
      expect(find.byType(TurnstileCheck), findsOneWidget);
      // No web view under test: the login goes ahead without a token, the
      // second time as quickly as the first.
      for (var i = 0; i < 2; i++) {
        auth.answers.add(const ServerException(400, 'Invalid credentials'));
        await tester.tap(find.byKey(const ValueKey('login_submit')));
        await tester.pump();
        await tester.pump();
      }
      expect(auth.sent, ['login:null', 'login:null']);
    });

    testWidgets('Linux shows no check, and offers the browser once the server '
        'asks for one', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        final auth = await pumpPassword(tester);
        expect(find.byType(TurnstileCheck), findsNothing);
        auth.answers.add(_missing);
        await tester.runAsync(() async {
          await tester.tap(find.byKey(const ValueKey('login_forgot_password')));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
        expect(auth.sent, ['recover:null']);
        expect(
          find.byKey(const ValueKey('turnstile_open_browser')),
          findsOneWidget,
        );
        expect(toasts.toasts, isEmpty);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(auth.sent, ['recover:null'], reason: 'cancelled, not retried');
        await tester.pump(const Duration(seconds: 3));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('the Disable 2FA dialogs each carry a check, small enough for '
        'a phone', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final auth = await pumpPassword(tester, methods: {'password', 'totp'});
      Future<void> tap(String key) async {
        await tester.ensureVisible(find.byKey(ValueKey(key)));
        await tester.tap(find.byKey(ValueKey(key)));
        await tester.pumpAndSettle();
      }

      void expectCheck() {
        final inDialog = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TurnstileCheck),
        );
        expect(tester.widget<TurnstileCheck>(inDialog).compact, isTrue);
      }

      await tap('login_disable_2fa');
      expectCheck();
      await tap('disable_2fa_send');
      expectCheck();
      expect(auth.sent, ['sms:null']);
      toasts.clearAll();
    });

    testWidgets('a phone says what went wrong instead', (tester) async {
      final auth = await pumpPassword(tester);
      auth.answers.add(_missing);
      await tester.tap(find.byKey(const ValueKey('login_submit')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('turnstile_open_browser')),
        findsNothing,
      );
      expect(toasts.toasts.single.message, 'Verify you\'re human');
    });
  });
}
