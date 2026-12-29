import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/dictation.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/ui/features/assistant/assistant_dictation.dart';
import 'package:admin/ui/features/assistant/assistant_panel.dart';

import '../../../_assistant_turn_harness.dart';
import '../../../_localization_helper.dart';

class _FakeDictation implements Dictation {
  _FakeDictation([this.access = DictationAccess.granted, this.onDevice = true]);

  DictationAccess access;
  bool onDevice;
  DictationAccess answer = DictationAccess.granted;
  StreamController<DictationEvent>? events;
  final calls = <String>[];

  void say(String text, {bool settled = false}) =>
      events!.add(DictationWords(text, settled: settled));

  void end(DictationEnd reason) => events!.add(DictationEnded(reason));

  @override
  Future<DictationStatus> status(String locale) async =>
      DictationStatus(access, onDevice: onDevice);

  @override
  Future<DictationAccess> request() async {
    calls.add('request');
    return access = answer;
  }

  @override
  Stream<DictationEvent> listen(String locale) {
    calls.add('listen $locale');
    return (events = StreamController<DictationEvent>()).stream;
  }

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> cancel() async => calls.add('cancel');
}

/// Android's prompt closed with Back.
class _RefusedOnce extends _FakeDictation {
  _RefusedOnce() : super(DictationAccess.notAsked);

  @override
  Future<DictationAccess> request() async => DictationAccess.denied;
}

AssistantController _controller(List<String> sent) => AssistantController(
  session: ValueNotifier(
    const AuthSession(
      baseUrl: 'https://example.com',
      isHosted: true,
      accountId: 'acc',
      userId: 'u1',
      currentCompanyId: 'co1',
      companies: [
        AuthCompany(
          id: 'co1',
          name: 'Co',
          displayName: 'Co',
          permissions: '',
          isAdmin: true,
          isOwner: false,
          enabledModules: -1,
          assistant: AssistantAvailability(
            available: true,
            consentVersion: 1,
            consentedVersion: 1,
            toolsHash: 'h',
          ),
        ),
      ],
    ),
  ),
  prefs: DevicePrefsStore(null)
    ..write(DevicePrefKeys.assistantInstallConsent, '1'),
  api: ApiClient(
    credentials: ValueNotifier<ApiCredentials?>(
      const ApiCredentials(
        baseUrl: 'https://example.com',
        token: 't',
        companyId: 'co1',
      ),
    ),
    passwordCache: PasswordCache(),
    onUnauthorized: () async {},
    httpClient: assistantTurnClient((req) async {
      sent.add(req.body);
      return http.Response('{}', 503);
    }),
  ),
  loadClients: (_, _) async => const {},
  saveAvailability: (_, _) async {},
  companyCurrencyId: (_) => '1',
  companyCurrencyCode: (_) => 'USD',
  locale: ValueNotifier(null),
  writesEnabled: ValueNotifier(true),
);

final _mic = find.byKey(const Key('assistant_dictate'));

String _typed(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField)).controller!.text;

Future<List<String>> _pump(
  WidgetTester tester,
  Dictation? dictation, {
  Size size = const Size(390, 780),
  InTheme theme = InTheme.light,
}) async {
  final sent = <String>[];
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final controller = _controller(sent);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const Key('shot'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildInTheme(theme),
        localizationsDelegates: kTestLocalizationsDelegates,
        home: Scaffold(
          backgroundColor: theme.surfaceAlt,
          body: AssistantPanel(
            controller: controller,
            formatter: null,
            dictation: dictation,
            onOpenRecord: (_, _) {},
            onClose: () {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return sent;
}

/// `DICTATION_SHOTS=<folder>` keeps a picture of each state, to look at.
Future<void> _shot(WidgetTester tester, String name) async {
  final folder = Platform.environment['DICTATION_SHOTS'];
  if (folder == null) return;
  final box = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('shot')),
  );
  await tester.runAsync(() async {
    final image = await box.toImage(pixelRatio: 2);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$folder/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// The words, for whoever looks: a test draws its own squares otherwise.
Future<void> _loadFonts() async {
  if (Platform.environment['DICTATION_SHOTS'] == null) return;
  final flutter = Platform.environment['FLUTTER_ROOT']!;
  for (final (family, path) in [
    ('Inter Tight', 'assets/fonts/InterTight.ttf'),
    (
      'MaterialIcons',
      '$flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ),
  ]) {
    final bytes = File(path).readAsBytesSync();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}

void main() {
  setUpAll(_loadFonts);

  group('the transcript', () {
    String heard(List<(String, bool)> parts) {
      final t = DictationTranscript();
      for (final (text, settled) in parts) {
        t.add(text, settled: settled);
      }
      return t.text;
    }

    test('each hearing replaces the one before it', () {
      expect(
        heard([
          ('Create', false),
          ('Create an', false),
          ('Create an invoice', true),
        ]),
        'Create an invoice',
      );
    });

    test('a new start after a pause keeps what was said before it', () {
      expect(
        heard([
          ('Create an invoice for Acme', true),
          ('Three', false),
          ('Three hours of design', true),
          ('Due Friday', true),
        ]),
        'Create an invoice for Acme Three hours of design Due Friday',
      );
    });

    test('one that goes on after a pause is not said twice', () {
      expect(
        heard([
          ('Create an invoice', true),
          ('Create an invoice for Acme', true),
          ('Create an invoice for Acme.', true),
        ]),
        'Create an invoice for Acme.',
      );
    });

    test('nothing heard changes nothing', () {
      expect(heard([('Hello', true), ('  ', false)]), 'Hello');
    });
  });

  test('a space only where one belongs', () {
    expect(joinDictated('for', 'Acme'), 'for Acme');
    expect(joinDictated('for ', 'Acme'), 'for Acme');
    expect(joinDictated('Acme', ', please'), 'Acme, please');
    expect(joinDictated('請求書', 'を作成'), '請求書を作成');
    expect(joinDictated('', 'Acme'), 'Acme');
  });

  testWidgets('what is said goes where the caret was, and is never sent by '
      'itself', (tester) async {
    final d = _FakeDictation();
    final sent = await _pump(tester, d);
    await _shot(tester, '1-ready');
    await tester.enterText(find.byType(TextField), 'Create an invoice for');
    await tester.pump();
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    expect(find.text('Listening'), findsOneWidget);
    expect(d.calls, ['listen en_US']);

    d.say('Acme for three hours of design');
    for (final l in [.2, .5, .9, .4, .7, 1.0, .3, .6, .8, .2, .5, .3, .6, .4]) {
      d.events!.add(DictationLevel(l));
    }
    await tester.pump();
    await tester.pump();
    expect(
      _typed(tester),
      'Create an invoice for Acme for three hours of design',
    );
    await _shot(tester, '3-listening');

    await tester.tap(_mic);
    await tester.pump();
    expect(find.text('Listening'), findsNothing);
    expect(d.calls.last, 'stop');
    // The last words may still be put right.
    d.say('Acme for 3 hours of design.', settled: true);
    d.end(DictationEnd.done);
    await tester.pumpAndSettle();
    expect(_typed(tester), 'Create an invoice for Acme for 3 hours of design.');
    await _shot(tester, '4-check');
    expect(sent, isEmpty);
  });

  testWidgets('the app explains before the system first asks', (tester) async {
    final d = _FakeDictation(DictationAccess.notAsked, false);
    await _pump(tester, d);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    expect(find.text('Dictate your message'), findsOneWidget);
    expect(find.textContaining('may use its servers'), findsOneWidget);
    await _shot(tester, '2-notice');
    // Dismissed: nothing is asked.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(d.calls, isEmpty);

    await tester.tap(_mic);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(d.calls, ['request', 'listen en_US']);
    d.end(DictationEnd.done);
    await tester.pumpAndSettle();
  });

  testWidgets('on the device, it says so', (tester) async {
    final d = _FakeDictation(DictationAccess.notAsked);
    await _pump(tester, d);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    expect(find.textContaining('on this device'), findsOneWidget);
    expect(find.textContaining('servers'), findsNothing);
  });

  testWidgets('refused, it points to the settings and asks no more', (
    tester,
  ) async {
    final d = _FakeDictation(DictationAccess.notAsked)
      ..answer = DictationAccess.denied;
    await _pump(tester, d);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
      find.text("Dictation isn't allowed for Invoice Ninja."),
      findsOneWidget,
    );
    expect(find.text('Open settings'), findsOneWidget);
    await _shot(tester, '5-denied');
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    expect(find.text('Dictate your message'), findsNothing);
    expect(d.calls, ['request']);
  });

  testWidgets('typing ends it, and the typed text stands', (tester) async {
    final d = _FakeDictation();
    await _pump(tester, d);
    await tester.tap(_mic);
    await tester.pump();
    d.say('Who owes me');
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'Who owes me the most?');
    await tester.pump();
    expect(d.calls.last, 'cancel');
    expect(find.text('Listening'), findsNothing);
    d.say('Who owes me money');
    await tester.pump();
    expect(_typed(tester), 'Who owes me the most?');
  });

  testWidgets('a pause ends it; silence says so until the user types', (
    tester,
  ) async {
    final d = _FakeDictation();
    await _pump(tester, d);
    await tester.tap(_mic);
    await tester.pump();
    d.say('Who owes me');
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(d.calls, isNot(contains('stop')));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(d.calls.last, 'stop');
    // A device that never says it is over.
    await tester.pump(AssistantDictation.finishing);
    expect(d.calls.last, 'cancel');
    expect(_typed(tester), 'Who owes me');

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    await tester.tap(_mic);
    await tester.pump();
    await tester.pump(AssistantDictation.silence);
    d.end(DictationEnd.nothing);
    await tester.pumpAndSettle();
    expect(find.textContaining("Didn't catch that"), findsOneWidget);
    await _shot(tester, '6-nothing');
    await tester.enterText(find.byType(TextField), 'W');
    await tester.pump();
    expect(find.textContaining("Didn't catch that"), findsNothing);
  });

  testWidgets('Send while listening sends what is in the box, once', (
    tester,
  ) async {
    final d = _FakeDictation();
    final sent = await _pump(tester, d);
    await tester.tap(_mic);
    await tester.pump();
    d.say('Who owes me the most');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward));
    await tester.pump();
    expect(d.calls.last, 'cancel');
    expect(_typed(tester), isEmpty);
    d.say('Who owes me the most right now');
    await tester.pump();
    expect(_typed(tester), isEmpty);
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(sent.where((b) => b.contains('Who owes me the most')), isNotEmpty);
    expect(jsonEncode(sent), isNot(contains('right now')));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('Esc stops it and keeps the words', (tester) async {
    final d = _FakeDictation();
    await _pump(tester, d, size: const Size(1200, 800));
    await _shot(tester, '7-mac');
    await tester.tap(_mic);
    await tester.pump();
    d.say('Who owes me');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(d.calls.last, 'stop');
    expect(_typed(tester), 'Who owes me');
    d.end(DictationEnd.done);
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('the app going out of sight stops it', (tester) async {
    final d = _FakeDictation();
    await _pump(tester, d);
    await tester.tap(_mic);
    await tester.pump();
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    expect(d.calls.last, 'stop');
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    d.end(DictationEnd.nothing);
    await tester.pumpAndSettle();
  });

  testWidgets('told it stays on the device, the user is told when it stops', (
    tester,
  ) async {
    final d = _FakeDictation(DictationAccess.notAsked);
    await _pump(tester, d);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(_mic);
    d.end(DictationEnd.nothing);
    await tester.pumpAndSettle();

    // The app went to a language the device has no model for.
    d.onDevice = false;
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pumpAndSettle();
    d.calls.clear();
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    expect(d.calls, isEmpty);
    await tester.tap(find.text('Continue'));
    await tester.pump(const Duration(seconds: 1));
    expect(d.calls.single, startsWith('listen'));
    d.end(DictationEnd.nothing);
    await tester.pumpAndSettle();

    // Once.
    d.calls.clear();
    await tester.tap(_mic);
    await tester.pump(const Duration(seconds: 1));
    expect(d.calls.single, startsWith('listen'));
    d.end(DictationEnd.nothing);
    await tester.pumpAndSettle();
  });

  testWidgets('a prompt refused this once says so, and may be asked again', (
    tester,
  ) async {
    final d = _RefusedOnce();
    await _pump(tester, d);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining("isn't allowed"), findsOneWidget);
    await tester.tap(_mic);
    await tester.pumpAndSettle();
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('no microphone where the device has no speech recognition', (
    tester,
  ) async {
    await _pump(tester, _FakeDictation(DictationAccess.unavailable));
    expect(_mic, findsNothing);
    expect(find.text('Ask a question or give a task'), findsOneWidget);
    await _pump(tester, null);
    expect(_mic, findsNothing);
  });

  testWidgets('dark', (tester) async {
    final d = _FakeDictation();
    await _pump(tester, d, theme: InTheme.dark);
    await tester.tap(_mic);
    await tester.pump();
    d.say('Who owes me the most right now?');
    d.events!.add(const DictationLevel(.8));
    await tester.pump();
    await tester.pump();
    await _shot(tester, '8-dark');
    d.end(DictationEnd.done);
    await tester.pumpAndSettle();
  });
}
