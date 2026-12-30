// What the morning message says (docs/money-brief.md § The morning message).

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/money_brief/money_brief_builder.dart';
import 'package:admin/domain/money_brief/money_brief_schedule.dart';
import 'package:admin/ui/features/money_brief/brief_words.dart';

import '../../../_localization_helper.dart';
import '../../../domain/money_brief/_brief_fixtures.dart';

void main() {
  Future<({String title, String body})> say(
    WidgetTester tester,
    MoneyBrief brief, {
    bool hasNumbers = true,
  }) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final d = brief.day;
    return BriefWords(context, null, d).message(
      BriefMessage(
        at: DateTime(d.year, d.month, d.day, 8),
        brief: brief,
        hasNumbers: hasNumbers,
      ),
      names: false,
    );
  }

  final late = [
    for (final id in ['a', 'b', 'c']) invoice(id, clientId: id, due: ago(9)),
  ];
  MoneyBrief of(List<Invoice> invoices, {bool whole = true, Date? on}) =>
      briefOf(
        invoices: invoices,
        quotes: [quote('q', clientId: 'a', until: (on ?? monday).addDays(1))],
        day: on ?? monday,
        change: (i) => i.having(
          invoices: BriefSource(
            invoices,
            known: whole ? BriefKnown.complete : BriefKnown.partial,
          ),
        ),
      );

  testWidgets('a count the device is not sure of has a plus', (tester) async {
    expect((await say(tester, of(late))).title, '3 clients to remind');
    expect(
      (await say(tester, of(late, whole: false))).title,
      '3+ clients to remind',
    );
    expect(
      (await say(tester, of([late.first], whole: false))).title,
      '1+ clients to remind',
    );
  });

  testWidgets('a later day speaks of invoices only when one is late', (
    tester,
  ) async {
    final on = ahead(1);
    expect(
      (await say(tester, of(late, on: on), hasNumbers: false)).title,
      'Some invoices may be late',
    );
    final quoteOnly = await say(
      tester,
      of(const [], on: on),
      hasNumbers: false,
    );
    expect(quoteOnly.title, '1 quote expires tomorrow');
    // And from when that is.
    expect(quoteOnly.body, startsWith('As of yesterday'));
  });

  testWidgets('hours to invoice show two decimals at most', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    String ready(String hours) => BriefWords(context, null, monday).ready(
      BriefReadyRow(
        clientId: 'a',
        clientName: 'A',
        hours: Decimal.parse(hours),
      ),
    );
    expect(ready('26.167'), contains('26.17 hours'));
    expect(ready('9.654'), contains('9.65 hours'));
    expect(ready('12.5'), contains('12.5 hours'));
    expect(ready('0.999'), contains('1 hour '));
    expect(ready('0.003'), contains('0.003 hours'));
  });
}
