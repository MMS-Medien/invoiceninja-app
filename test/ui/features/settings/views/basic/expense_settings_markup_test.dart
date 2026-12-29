import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/views/basic/expense_settings_screen.dart';

import '../../../shell/_shell_test_helpers.dart';

/// Expense Settings → Billing expenses: the company's default markup and
/// minimum, each once the server has sent it; until then the user's own synced
/// percent (`flutter_expense_billing.markup`) and no minimum. Saved with the
/// page; empty is none.
void main() {
  Future<ShellFixture> pumpScreen(
    WidgetTester tester, {
    Map<String, Object?> settings = const {},
    Map<String, dynamic> company = const {},
    bool settingsRow = true,
  }) async {
    final fixture = await buildFixture(
      companies: [
        FakeCompany(
          id: 'co1',
          name: 'Co',
          isAdmin: true,
          isOwner: true,
          settings: company,
        ),
      ],
    );
    addTearDown(fixture.dispose);
    if (settingsRow) {
      await fixture.db.userSettingsDao.upsert(
        UserSettingsCompanion(
          companyId: const Value('co1'),
          userId: const Value('u1'),
          updatedAt: const Value(0),
          extraJson: Value(jsonEncode(settings)),
          tableColumnsJson: const Value('{}'),
        ),
      );
    }
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        ChangeNotifierProvider<SettingsLevelController>.value(
          value: fixture.services.settingsLevel,
          child: const ExpenseSettingsScreen(),
        ),
      ),
    );
    await _settle(tester);
    return fixture;
  }

  Finder field() => find.byKey(const Key('expense_markup_field'));
  Finder minimum() => find.byKey(const Key('minimum_markup_field'));

  String textOf(WidgetTester tester, Finder field) =>
      tester.widget<TextField>(field).controller!.text;

  Future<Map<String, dynamic>> company(ShellFixture f) async =>
      (await f.services.company.get('co1'))!.rawSettings;

  Future<Map<String, dynamic>> stored(ShellFixture f) async =>
      (await f.services.userSettings.getSettings('co1'))!;

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Save').first);
    await _settle(tester);
  }

  testWidgets('a typed default is saved under the flutter_ key', (
    tester,
  ) async {
    final fixture = await pumpScreen(tester);
    expect(find.text('Billing expenses'), findsOneWidget);
    expect(find.text('Default markup'), findsWidgets);

    await tester.enterText(field(), '12.5');
    await _settle(tester);
    await save(tester);

    expect((await stored(fixture))['flutter_expense_billing'], {
      'markup': '12.5',
    });
    await _dispose(tester);
  });

  testWidgets('emptying the field clears the default', (tester) async {
    final fixture = await pumpScreen(
      tester,
      settings: {
        'flutter_expense_billing': {'markup': '10'},
      },
    );
    expect(tester.widget<TextField>(field()).controller!.text, '10');

    await tester.enterText(field(), '');
    await _settle(tester);
    await save(tester);

    final billing =
        (await stored(fixture))['flutter_expense_billing'] as Map? ?? {};
    expect(billing.containsKey('markup'), isFalse);
    await _dispose(tester);
  });

  testWidgets('a server without the company settings: the user\'s own percent, '
      'its note, and no minimum', (tester) async {
    await pumpScreen(tester);
    expect(field(), findsOneWidget);
    expect(find.textContaining('Other users set their own'), findsOneWidget);
    expect(minimum(), findsNothing);
    expect(find.textContaining('inimum'), findsNothing);
    await _dispose(tester);
  });

  testWidgets('the company\'s percent and minimum are edited and saved with '
      'the company, not on the user', (tester) async {
    final fixture = await pumpScreen(
      tester,
      company: {'default_expense_markup': 10, 'minimum_expense_markup': '5'},
    );
    expect(textOf(tester, field()), '10');
    expect(Decimal.parse(textOf(tester, minimum())), Decimal.fromInt(5));
    expect(find.textContaining('Other users set their own'), findsNothing);
    expect(find.byKey(const ValueKey('own_markup_notice')), findsNothing);

    await tester.enterText(field(), '12.5');
    await tester.enterText(minimum(), 'abc');
    await _settle(tester);
    expect(
      find.text('Invalid amount. Number/Decimal values only.'),
      findsOneWidget,
    );
    await save(tester);
    expect((await company(fixture))['default_expense_markup'], 10);

    await tester.enterText(minimum(), '2.5');
    await _settle(tester);
    await save(tester);
    final saved = await company(fixture);
    expect(saved['default_expense_markup'], 12.5);
    expect(saved['minimum_expense_markup'], '2.5');
    expect((await stored(fixture))['flutter_expense_billing'], isNull);

    await tester.enterText(field(), '');
    await tester.enterText(minimum(), '');
    await _settle(tester);
    await save(tester);
    final cleared = await company(fixture);
    expect(cleared['default_expense_markup'], 0);
    expect(cleared['minimum_expense_markup'], '0');
    await _dispose(tester);
  });

  testWidgets('each setting shows on its own', (tester) async {
    await pumpScreen(tester, company: {'default_expense_markup': 0});
    expect(minimum(), findsNothing);
    expect(find.textContaining('Other users set their own'), findsNothing);
    await _dispose(tester);

    final fixture = await pumpScreen(
      tester,
      company: {'minimum_expense_markup': 0},
    );
    expect(minimum(), findsOneWidget);
    expect(find.textContaining('Other users set their own'), findsOneWidget);
    // The percent is still the user's own, the minimum the company's.
    await tester.enterText(field(), '10');
    await tester.enterText(minimum(), '5');
    await _settle(tester);
    await save(tester);
    expect((await stored(fixture))['flutter_expense_billing'], {
      'markup': '10',
    });
    final saved = await company(fixture);
    expect(saved['minimum_expense_markup'], 5);
    expect(saved.containsKey('default_expense_markup'), isFalse);
    await _dispose(tester);
  });

  testWidgets('a user\'s own percent is named while the company has none, and '
      'Use for everyone fills the company\'s', (tester) async {
    final fixture = await pumpScreen(
      tester,
      settings: {
        'flutter_expense_billing': {'markup': '10'},
      },
      company: {'default_expense_markup': 0, 'minimum_expense_markup': 0},
    );
    final notice = find.byKey(const ValueKey('own_markup_notice'));
    expect(textOf(tester, field()), '');
    expect(find.textContaining('your own 10% markup is used'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('own_markup_share')));
    await _settle(tester);
    expect(textOf(tester, field()), '10');
    expect(notice, findsNothing);
    // Nothing is written before Save.
    expect((await company(fixture))['default_expense_markup'], 0);

    await save(tester);
    expect((await company(fixture))['default_expense_markup'], 10);
    await _dispose(tester);
  });

  testWidgets('Remove takes the user\'s own away, on Save', (tester) async {
    final fixture = await pumpScreen(
      tester,
      settings: {
        'flutter_expense_billing': {'markup': '10'},
      },
      company: {'default_expense_markup': 0},
    );
    await tester.tap(find.byKey(const ValueKey('own_markup_remove')));
    await _settle(tester);
    expect(find.byKey(const ValueKey('own_markup_notice')), findsNothing);
    expect((await stored(fixture))['flutter_expense_billing'], isNotNull);
    await save(tester);
    final own = (await stored(fixture))['flutter_expense_billing'] as Map?;
    expect(own?['markup'], isNull);
    expect((await company(fixture))['default_expense_markup'], 0);
    await _dispose(tester);
  });

  testWidgets('with no settings on the device yet, the save fails and says '
      'so', (tester) async {
    final fixture = await pumpScreen(tester, settingsRow: false);
    await tester.enterText(field(), '10');
    await _settle(tester);
    await save(tester);

    expect(
      find.textContaining("Your default markup couldn't be saved"),
      findsOneWidget,
    );
    expect(find.text('Successfully saved settings'), findsNothing);
    expect(await fixture.services.userSettings.getSettings('co1'), isNull);
    await _dispose(tester);
  });

  testWidgets('an invalid default says why and is not saved', (tester) async {
    final fixture = await pumpScreen(tester);
    await tester.enterText(field(), 'abc');
    await _settle(tester);
    expect(find.text('Enter a percent from 0 to 1000.'), findsOneWidget);

    await save(tester);
    expect((await stored(fixture))['flutter_expense_billing'], isNull);
    await _dispose(tester);
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 1));
}
