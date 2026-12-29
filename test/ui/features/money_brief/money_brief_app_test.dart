// The money brief in the app itself: its route in the real router and shell,
// the email it opens and comes back from, and its message (docs/money-brief.md).

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/money_brief_controller.dart';
import 'package:admin/app/money_brief_scheduler.dart';
import 'package:admin/app/nav_history_controller.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/ui/features/money_brief/views/money_brief_screen.dart';
import 'package:admin/ui/features/shell/widgets/command_palette.dart';
import 'package:admin/ui/features/shell/widgets/in_sidebar.dart';

import '../../../_localization_helper.dart';
import '../../../_support/record_screen_harness.dart';
import '../shell/_shell_test_helpers.dart';
import '_brief_server.dart';

class _App {
  _App(this.tester, this.fixture, this.router, this.history);
  final WidgetTester tester;
  final ShellFixture fixture;
  final GoRouter router;
  final NavHistoryController history;

  Services get services => fixture.services;
  String get at => router.routerDelegate.currentConfiguration.uri.toString();

  Future<void> settle([int rounds = 8]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> until(bool Function() done, String what) async {
    for (var i = 0; i < 100; i++) {
      if (done()) return;
      await settle(1);
    }
    fail('timed out waiting for $what, at $at');
  }

  bool has(String text) => find.text(text).evaluate().isNotEmpty;
}

const _acme = FakeCompany(id: 'co1', name: 'Acme', settings: briefSettings);

void main() {
  /// What the app handed to the platform, by method.
  late List<MethodCall> platform;
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');

  void app(
    String description,
    Future<void> Function(_App app) body, {
    BriefServer Function() server = designMorning,
    List<FakeCompany> companies = const [_acme],
    String at = '/brief',
    Size size = const Size(400, 1400),
    Future<void> Function(Services services)? seed,
  }) => testWidgets(description, (tester) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    platform = [];
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    for (final c in [channel, LocalNotifications.briefChannel]) {
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(c, (call) async {
        platform.add(call);
        return switch (call.method) {
          'initialize' ||
          'areNotificationsEnabled' ||
          'requestNotificationsPermission' => true,
          _ => null,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(c, null));
    }
    late ShellFixture fixture;
    await tester.runAsync(() async {
      fixture = await buildFixture(
        companies: companies,
        closeStreamsSynchronously: true,
        online: true,
        httpClient: server().client,
      );
      await seedUsd(fixture.services);
      await seed?.call(fixture.services);
    });
    final services = fixture.services;
    final router = buildRouter(
      isAuthenticated: () => true,
      postLoginRoute: () => '/clients',
      refreshListenable: ValueNotifier<int>(0),
      registry: services.entityRegistry,
      initialLocation: at,
    );
    final history = NavHistoryController.fromRouter(
      router: router,
      session: services.auth.session,
    );
    final app = _App(tester, fixture, router, history);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<Services>.value(value: services),
          ChangeNotifierProvider<NavHistoryController>.value(value: history),
        ],
        child: MaterialApp.router(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await app.settle();
    try {
      await body(app);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      history.dispose();
      router.dispose();
      await tester.pump(const Duration(seconds: 10));
      await tester.runAsync(fixture.dispose);
    }
  });

  final sending = designMorning();
  app(
    'a reminder sent from the brief comes back to it, says so, and the next '
    'client is up',
    (app) async {
      await app.until(() => app.has('3 clients to remind'), 'the brief');
      await app.tester.tap(find.byKey(const ValueKey('brief_primary')));
      await app.until(() => app.at.startsWith('/invoices/i0142/email'), 'it');
      await app.until(
        () => find.widgetWithText(FilledButton, 'Send').evaluate().isNotEmpty,
        'the email',
      );
      await app.tester.tap(find.widgetWithText(FilledButton, 'Send').first);
      await app.until(() => app.at == '/brief', 'the way back');
      await app.until(() => app.has('Harbor Coffee reminded'), 'the word');
      expect(find.text('2 clients to remind'), findsOneWidget);
      expect(find.byKey(const ValueKey('brief_lead_lakeside')), findsOneWidget);
      expect(
        sending.asked.where((r) => r.url.path.endsWith('/emails')),
        hasLength(1),
      );
    },
    server: () => sending
      ..answer = (r) => r.url.path.endsWith('/emails')
          ? jsonOk({'data': sending.late.first})
          : null,
  );

  app(
    'a user who may not see invoices is not let in',
    (app) async {
      expect(
        MoneyBriefController.mayOpen(app.services.auth.session.value),
        false,
      );
      expect(app.at, isNot('/brief'));
      expect(find.byType(MoneyBriefScreen), findsNothing);
    },
    companies: const [
      FakeCompany(
        id: 'co1',
        name: 'Acme',
        isOwner: false,
        isAdmin: false,
        permissions: 'view_client',
        settings: briefSettings,
      ),
    ],
  );

  app(
    'a tap on the morning message opens the brief, of its own company',
    (app) async {
      expect(app.at, startsWith('/clients'));
      await app.until(
        () => platform.any((c) => c.method == 'initialize'),
        'the start',
      );
      await app.tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(
          const MethodCall('didReceiveNotificationResponse', {
            'notificationId': 7111,
            'actionId': null,
            'input': null,
            'payload': 'money_brief:co2',
            'notificationResponseType': 0,
          }),
        ),
        (_) {},
      );
      await app.until(() => app.at == '/brief', 'the brief');
      expect(app.services.auth.session.value!.currentCompanyId, 'co2');
    },
    companies: const [
      _acme,
      FakeCompany(id: 'co2', name: 'Bravo', settings: briefSettings),
    ],
    at: '/clients',
    seed: (s) => s.moneyBrief.setPrefs(s.moneyBrief.prefs.copyWith(on: true)),
  );

  app(
    'on, the message is planned from the shell without names; App Lock keeps '
    'them out whatever the choice',
    (app) async {
      await app.until(
        () => platform.any((c) => c.method == 'initialize'),
        'the start',
      );
      await app.tester.runAsync(() => app.services.moneyBrief.refresh());
      Future<void> replan() async {
        unawaited(app.services.moneyBriefScheduler!.replan());
        await app.settle();
      }

      // The test's platform is Android, which posts it itself.
      Map<Object?, Object?> first() =>
          platform
                  .lastWhere(
                    (c) =>
                        c.method == 'schedule' &&
                        MoneyBriefScheduler.ids.contains(
                          (c.arguments as Map)['id'],
                        ) &&
                        // Not a later day's, which has no numbers.
                        (c.arguments as Map)['title'] !=
                            'Some invoices may be late',
                  )
                  .arguments
              as Map;
      await replan();
      // 3 before eight in the morning, 4 for tomorrow's after it.
      expect(first()['title'], matches(r'^[34] clients to remind$'));
      expect(first()['company'], 'co1');
      expect('${first()['body']}', isNot(contains('Harbor')));

      await app.services.moneyBrief.setPrefs(
        app.services.moneyBrief.prefs.copyWith(showDetails: true),
      );
      await replan();
      expect('${first()['body']}', contains('Harbor Coffee'));

      await app.tester.runAsync(
        () => app.services.auth.setBiometricEnabled(true),
      );
      await app.settle();
      await replan();
      expect('${first()['body']}', isNot(contains('Harbor')));
    },
    at: '/clients',
    seed: (s) => s.moneyBrief.setPrefs(
      s.moneyBrief.prefs.copyWith(on: true, days: {1, 2, 3, 4, 5, 6, 7}),
    ),
  );

  app(
    'after a visit, Dashboard in the side menu is the dashboard, and Clients '
    'is where it was left',
    (app) async {
      Future<void> pick(String label) async {
        await app.tester.tap(
          find
              .descendant(
                of: find.byType(InSidebar),
                matching: find.text(label),
              )
              .first,
        );
        await app.settle();
      }

      app.router.go('/clients/harbor?view=full');
      await app.settle();
      app.router.go('/brief');
      await app.until(() => app.has('3 clients to remind'), 'the brief');
      await pick('Clients');
      expect(app.at, startsWith('/clients/harbor'));
      await pick('Dashboard');
      expect(app.at, '/dashboard');
    },
    at: '/clients',
    size: const Size(1400, 1400),
  );

  app('the command palette finds it by name', (app) async {
    unawaited(
      showCommandPalette(
        app.router.routerDelegate.navigatorKey.currentContext!,
      ),
    );
    await app.settle();
    await app.tester.enterText(find.byType(TextField).last, 'money br');
    await app.settle();
    await app.tester.tap(find.text('Money brief').last);
    await app.until(() => app.at == '/brief', 'the brief');
  }, at: '/clients');
}
