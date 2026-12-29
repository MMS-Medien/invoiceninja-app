// Device Settings → Notifications: the daily money brief
// (docs/money-brief.md § The morning message).

import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart' show SemanticsData;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/ui/features/settings/widgets/money_brief_section.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';
import '../../shell/_shell_test_helpers.dart';

void main() {
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');

  /// The platform's answers.
  var allowed = true;
  late List<String> asked;
  late ShellFixture fixture;

  void section(String description, Future<void> Function(WidgetTester) body) =>
      testWidgets(description, (tester) async {
        tester.view.physicalSize = const Size(400, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        asked = [];
        AndroidFlutterLocalNotificationsPlugin.registerWith();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          (call) async {
            asked.add(call.method);
            return switch (call.method) {
              'initialize' => true,
              'areNotificationsEnabled' ||
              'requestNotificationsPermission' => allowed,
              _ => null,
            };
          },
        );
        addTearDown(
          () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            channel,
            null,
          ),
        );
        await tester.runAsync(() async {
          fixture = await buildFixture(
            companies: const [FakeCompany(id: 'co1', name: 'Acme')],
            closeStreamsSynchronously: true,
          );
        });
        await tester.pumpWidget(
          wrapWithShell(
            fixture.services,
            const Scaffold(
              body: SingleChildScrollView(child: MoneyBriefSection()),
            ),
          ),
        );
        await _settle(tester);
        try {
          await body(tester);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(seconds: 1));
          await tester.runAsync(fixture.dispose);
        }
      });

  setUp(() => allowed = true);

  final toggle = find.byKey(const Key('money_brief_on'));
  final blocked = find.byKey(const Key('money_brief_blocked'));
  final details = find.byKey(const Key('money_brief_details'));
  Finder inPreview(String text) => find.descendant(
    of: find.byKey(const Key('money_brief_preview')),
    matching: find.textContaining(text),
  );

  section('off by default, and permission is asked only once it is turned on', (
    tester,
  ) async {
    final c = fixture.services.moneyBrief;
    expect(c.prefs.on, isFalse);
    expect(details, findsNothing);
    expect(asked, isNot(contains('requestNotificationsPermission')));

    allowed = false;
    await tester.tap(toggle);
    await _settle(tester);
    expect(c.prefs.on, isTrue);
    expect(asked, contains('requestNotificationsPermission'));
    // Refused: said, with the way to change it.
    expect(blocked, findsOneWidget);
    expect(find.text('Notifications are off for Invoice Ninja'), findsOne);
    expect(find.text('Open settings'), findsOneWidget);
    expect(details, findsOneWidget);

    await tester.tap(toggle);
    await _settle(tester);
    expect(c.prefs.on, isFalse);
    expect(blocked, findsNothing);
  });

  section('allowed: nothing said about it, and the names only when asked', (
    tester,
  ) async {
    final c = fixture.services.moneyBrief;
    await tester.tap(toggle);
    await _settle(tester);
    expect(blocked, findsNothing);
    expect(inPreview('3 clients to remind'), findsOneWidget);
    expect(inPreview('Harbor Coffee'), findsNothing);

    await tester.tap(details);
    await _settle(tester);
    expect(c.prefs.showDetails, isTrue);
    expect(inPreview('Harbor Coffee'), findsOneWidget);

    // App Lock keeps them out, whatever was chosen.
    await tester.runAsync(
      () => fixture.services.auth.setBiometricEnabled(true),
    );
    await _settle(tester);
    expect(inPreview('Harbor Coffee'), findsNothing);
    await tester.tap(details);
    await _settle(tester);
    expect(c.prefs.showDetails, isTrue, reason: 'the choice is kept');
  });

  group('the days', () {
    final formatter = Formatter(
      settings: CompanyFormatSettings.fallback,
      currencies: const {},
      countries: const {},
      dateFormats: const {},
    );

    Future<Set<int>> pump(
      WidgetTester tester, {
      required int firstDay,
      Set<int> days = const {1, 2, 3, 4, 5},
    }) async {
      var now = days;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => BriefDayStrip(
                days: now,
                firstDay: firstDay,
                formatter: formatter,
                onChanged: (d) => setState(() => now = d),
              ),
            ),
          ),
        ),
      );
      return now;
    }

    List<String> read(WidgetTester tester) => [
      for (final t in tester.widgetList<Text>(find.byType(Text))) t.data!,
    ];

    testWidgets('in the week\'s own order', (tester) async {
      await pump(tester, firstDay: 0);
      expect(read(tester).first, 'Sun');
      expect(read(tester).last, 'Sat');
      await pump(tester, firstDay: 1);
      expect(read(tester).first, 'Mon');
      expect(read(tester).last, 'Sun');
      await pump(tester, firstDay: 6);
      expect(read(tester).take(3), ['Sat', 'Sun', 'Mon']);
    });

    testWidgets('each is spoken in full, with whether it is on', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(tester, firstDay: 1);
      SemanticsData data(String name) =>
          tester.getSemantics(find.bySemanticsLabel(name)).getSemanticsData();
      expect(data('Wednesday').flagsCollection.isSelected, Tristate.isTrue);
      expect(data('Sunday').flagsCollection.isSelected, Tristate.isFalse);
      handle.dispose();
    });

    testWidgets('one at a time, but never none: the switch is for that', (
      tester,
    ) async {
      final got = <Set<int>>[];
      Future<void> strip(Set<int> days) => tester.pumpWidget(
        MaterialApp(
          theme: buildInTheme(InTheme.light),
          home: Scaffold(
            body: BriefDayStrip(
              days: days,
              firstDay: 1,
              formatter: formatter,
              onChanged: got.add,
            ),
          ),
        ),
      );
      await strip({1, 2});
      await tester.tap(find.byKey(const ValueKey('brief_day_2')));
      await tester.tap(find.byKey(const ValueKey('brief_day_7')));
      expect(got, [
        {1},
        {1, 2, 7},
      ]);
      await strip({1});
      await tester.tap(find.byKey(const ValueKey('brief_day_1')));
      expect(got, hasLength(2));
    });
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 60));
  }
}
