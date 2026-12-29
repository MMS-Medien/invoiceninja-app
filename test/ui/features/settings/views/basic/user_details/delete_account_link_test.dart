import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/ui/features/settings/settings_routes.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/settings_screen.dart';
import 'package:admin/ui/features/settings/views/settings_shell.dart';

import '../../../../shell/_shell_test_helpers.dart';

/// User Details offers Delete Account to an owner, and it opens the Danger
/// Zone, where the delete is: an App Store reviewer didn't find that tab.
void main() {
  Future<GoRouter> open(
    WidgetTester tester, {
    required List<FakeCompany> companies,
  }) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await buildFixture(
      companies: companies,
      currentCompanyId: 'co1',
      plan: 'enterprise',
      closeStreamsSynchronously: true,
      httpClient: MockClient(
        (_) async => http.Response(
          '{"data":[],"meta":{"pagination":{"total":0,"count":0,'
          '"per_page":50,"current_page":1,"total_pages":1}}}',
          200,
          headers: {'content-type': 'application/json'},
        ),
      ),
    );
    addTearDown(fixture.dispose);
    await fixture.db.userSettingsDao.upsert(
      UserSettingsCompanion.insert(
        companyId: 'co1',
        userId: 'u1',
        updatedAt: 0,
      ),
    );
    await fixture.db.userDao.upsert(
      UsersCompanion.insert(
        id: 'u1',
        companyId: 'co1',
        firstName: 'Ann',
        lastName: 'Lee',
        email: 'ann@example.com',
        phone: '',
        languageId: '',
        signature: '',
        payload: '{}',
        updatedAt: 0,
      ),
    );
    await fixture.services.auth.restore();
    fixture.services.refreshScheduler.stop();
    final router = GoRouter(
      initialLocation: '/settings/user_details',
      routes: [
        ShellRoute(
          builder: (context, state, child) => SettingsShell(child: child),
          routes: [
            GoRoute(
              path: '/settings',
              builder: (_, _) => const SettingsScreen(),
              routes: settingsRoutes,
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsLevelController>(
        create: (_) => SettingsLevelController(),
        child: wrapWithShell(
          fixture.services,
          Router.withConfig(config: router),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    return router;
  }

  String location(GoRouter r) =>
      r.routerDelegate.currentConfiguration.uri.toString();
  final button = find.widgetWithText(OutlinedButton, 'Delete Account');

  testWidgets('an owner reaches the Danger Zone from User Details', (
    tester,
  ) async {
    final router = await open(
      tester,
      companies: const [FakeCompany(id: 'co1', name: 'Co')],
    );
    expect(button, findsOneWidget);
    expect(
      find.text(
        'Warning: This will permanently delete your account, there is '
        'no undo.',
      ),
      findsOneWidget,
    );
    await tester.ensureVisible(button);
    await tester.tap(button);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(location(router), '/settings/account_management/danger_zone');
    // The delete itself is still only there, behind its own confirmation.
    expect(find.text('Purge Data'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('with other companies it says the last one takes the account', (
    tester,
  ) async {
    await open(
      tester,
      companies: const [
        FakeCompany(id: 'co1', name: 'Co'),
        FakeCompany(id: 'co2', name: 'Two'),
      ],
    );
    expect(button, findsOneWidget);
    expect(
      find.text('Deleting your last company deletes your account.'),
      findsOneWidget,
    );
  });

  testWidgets('someone who is not an owner is not offered it', (tester) async {
    await open(
      tester,
      companies: const [FakeCompany(id: 'co1', name: 'Co', isOwner: false)],
    );
    expect(find.byIcon(Icons.logout), findsWidgets);
    expect(button, findsNothing);
  });
}
