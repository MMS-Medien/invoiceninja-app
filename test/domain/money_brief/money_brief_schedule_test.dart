import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/money_brief/money_brief_builder.dart';
import 'package:admin/domain/money_brief/money_brief_memory.dart';
import 'package:admin/domain/money_brief/money_brief_schedule.dart';

import '_brief_fixtures.dart';

void main() {
  const on = MoneyBriefPrefs(on: true);
  // Local, as the clock on the wall is what the time means.
  final monday7 = DateTime(2026, 12, 28, 7);

  List<BriefMessage> plan({
    List<Invoice> invoices = const [],
    List<Quote> quotes = const [],
    MoneyBriefPrefs prefs = on,
    BriefTold? told,
    DateTime? now,
  }) => planMoneyBrief(
    prefs: prefs,
    told: told,
    now: now ?? monday7,
    briefFor: (day) => briefOf(invoices: invoices, quotes: quotes, day: day),
  );

  List<Date> days(List<BriefMessage> plan) => [
    for (final m in plan) m.brief.day,
  ];

  test('off until turned on', () {
    expect(
      plan(
        prefs: const MoneyBriefPrefs(),
        invoices: [invoice('1', due: ago(9))],
      ),
      isEmpty,
    );
    expect(MoneyBriefPrefs.decode(null).on, isFalse);
    expect(MoneyBriefPrefs.decode('nonsense').on, isFalse);
  });

  test('said once, at the time chosen, by the clock on the wall', () {
    final p = plan(invoices: [invoice('1', due: ago(9))]);
    expect(p.single.at, DateTime(2026, 12, 28, 8));
    expect(p.single.hasNumbers, isTrue);
  });

  test('nothing to act on, nothing said: falling due is not', () {
    expect(plan(invoices: [invoice('1', due: ahead(1))]), hasLength(0));
    expect(plan(quotes: [quote('1', until: ahead(9))]), isEmpty);
  });

  test('a user who may not send emails is told nothing', () {
    MoneyBrief at(Date day, {required bool mayRemind}) => buildMoneyBrief(
      MoneyBriefInputs(
        companyId: 'co',
        asOf: noon,
        now: noon,
        invoices: BriefSource([invoice('1', due: ago(9))]),
        quotes: BriefSource([quote('q', until: ahead(1))]),
        mayRemind: mayRemind,
      ),
      day: day,
      recordedFrom: day,
    );
    for (final may in [true, false]) {
      final messages = planMoneyBrief(
        prefs: on,
        told: null,
        now: monday7,
        briefFor: (day) => at(day, mayRemind: may),
      );
      expect(messages.isNotEmpty, may);
    }
  });

  test('later days speak only of what is new on them, without numbers', () {
    // Late enough on Monday, and a second client on Wednesday.
    final p = plan(
      invoices: [
        invoice('1', clientId: 'a', due: ago(9)),
        invoice('2', clientId: 'b', due: ago(1)),
      ],
    );
    expect(days(p), [monday, ahead(2)]);
    expect(p.map((m) => m.hasNumbers), [true, false]);
  });

  test('a quote is news two days before it ends', () {
    expect(days(plan(quotes: [quote('q', until: ahead(4))])), [ahead(2)]);
  });

  test('back from a wait is news', () {
    final p = planMoneyBrief(
      prefs: on,
      told: BriefTold(at: monday7, keys: {'c:harbor@2026-12-22'}),
      now: monday7,
      briefFor: (day) => briefOf(
        invoices: [invoice('1', due: ago(9))],
        change: (i) => i.having(snoozes: {'harbor': ahead(1)}),
        day: day,
      ),
    );
    expect(days(p), [ahead(1)]);
  });

  test('old news waits a week', () {
    final invoices = [invoice('1', due: ago(30))];
    final keys = briefOf(invoices: invoices).newsKeys;
    BriefTold at(int day) =>
        BriefTold(at: DateTime(2026, 12, day, 8), keys: keys);
    expect(plan(invoices: invoices, told: at(24)), isEmpty);
    expect(days(plan(invoices: invoices, told: at(22))), [ahead(1)]);
  });

  test('three chosen days ahead, and only chosen ones', () {
    // One new client late enough every day.
    final invoices = [
      for (var i = -3; i < 12; i++)
        invoice('$i', clientId: '$i', due: ahead(i)),
    ];
    expect(days(plan(invoices: invoices)), [monday, ahead(1), ahead(2)]);
    // Eight has passed, and Friday is followed by Monday.
    expect(days(plan(invoices: invoices, now: DateTime(2026, 12, 31, 9))), [
      ahead(4),
      ahead(7),
      ahead(8),
    ]);
    expect(
      days(
        plan(
          invoices: invoices,
          prefs: on.copyWith(days: {DateTime.sunday}),
        ),
      ).first,
      ahead(6),
    );
  });

  test('says how old its numbers are only when they are not from that day', () {
    final sameDay = plan(invoices: [invoice('1', due: ago(9))]).single;
    expect(sameDay.asOf, isNull);
    final next = plan(
      invoices: [invoice('1', due: ago(9))],
      now: DateTime(2026, 12, 28, 9),
    ).single;
    expect(next.brief.day, ahead(1));
    expect(next.asOf, noon.toLocal());
  });

  test(
    'a message whose time has come was told; an opened brief is no news',
    () {
      final invoices = [invoice('1', due: ago(9))];
      final messages = plan(invoices: invoices);
      var log = const BriefMessageLog().planned('co', messages);
      expect(log.settled(monday7).told, isEmpty);
      log = BriefMessageLog.decode(log.encode());
      log = log.settled(DateTime(2026, 12, 28, 8, 1));
      expect(plan(invoices: invoices, told: log.told['co']), isEmpty);
      expect(log.pending!.messages, isEmpty);

      final seen = const BriefMessageLog().seen(
        briefOf(invoices: invoices),
        monday7,
      );
      final read = BriefMessageLog.decode(seen.encode());
      expect(plan(invoices: invoices, told: read.told['co']), isEmpty);
      expect(read.told['other'], isNull);
    },
  );

  test('the brief day before', () {
    expect(previousBriefDay(monday, MoneyBriefPrefs.workWeek), ago(3));
    expect(previousBriefDay(ahead(1), MoneyBriefPrefs.workWeek), monday);
    expect(previousBriefDay(monday, {DateTime.monday}), ago(7));
  });

  test('the choices survive being stored', () {
    const p = MoneyBriefPrefs(
      on: true,
      minutes: 555,
      days: {2, 7},
      showDetails: true,
    );
    final back = MoneyBriefPrefs.decode(p.encode());
    expect((back.on, back.minutes, back.showDetails), (true, 555, true));
    expect(back.days, {2, 7});
    expect(MoneyBriefPrefs.decode('{"on":true,"days":[]}').days, isNotEmpty);
  });

  group('memory', () {
    test('snoozes follow a client created offline, and are forgotten', () {
      final s = BriefSnoozes.empty
          .until('co', 'tmp_1', ahead(3), today: monday)
          .until('co', 'b', ahead(7), today: monday);
      expect(s.temporaryIds, {'tmp_1'});
      final bound = BriefSnoozes.decode(s.encode()).rebound({'tmp_1': 'real'});
      expect(bound.forCompany('co'), {'real': ahead(3), 'b': ahead(7)});
      expect(identical(bound.rebound({'tmp_1': 'real'}), bound), isTrue);
      final later = bound.until('co', 'c', ahead(30), today: ahead(12));
      expect(later.forCompany('co').keys, ['b', 'c']);
      expect(later.without('co', 'b').forCompany('co').keys, ['c']);
    });

    test('the reminders sent are kept by document', () {
      final log = ReminderSends.empty.adding(
        companyId: 'co',
        entity: 'invoice',
        id: '1',
        sent: SentReminder(template: 'reminder2', at: noon),
      );
      final back = ReminderSends.decode(log.encode());
      expect(back.of('co', 'invoice', '1')!.template, 'reminder2');
      expect(back.of('co', 'quote', '1'), isNull);
      expect(back.of('other', 'invoice', '1'), isNull);
      expect(ReminderSends.decode('[1]').forCompany('co'), isEmpty);
    });
  });
}
