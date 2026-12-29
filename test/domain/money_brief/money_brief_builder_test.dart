import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/money_brief/money_brief_builder.dart';
import 'package:admin/domain/money_brief/money_brief_memory.dart';

import '_brief_fixtures.dart';

Decimal d(String v) => Decimal.parse(v);

void main() {
  group('who to remind', () {
    test('one row a client, the largest and longest late first', () {
      final brief = briefOf(
        invoices: [
          // 100 × 40 = 4,000 beats 1,000 × 3 = 3,000.
          invoice('1', clientId: 'big', balance: 1000, due: ago(3)),
          invoice('2', clientId: 'old', balance: 60, due: ago(40)),
          invoice('3', clientId: 'old', balance: 40, due: ago(40)),
        ],
      );
      expect(brief.remind.rows.map((r) => r.clientId), ['old', 'big']);
      final lead = brief.lead!;
      expect(lead.amount, d('100'));
      expect(lead.weight, d('4000'));
      expect(lead.invoices.map((i) => i.id), ['2', '3']);
      expect(lead.daysLate, 40);
      expect(brief.remind.total, BriefMoney(d('1100')));
    });

    test('drafts, paid, cancelled, reversed, deleted and closed clients are '
        'left out', () {
      final brief = briefOf(
        invoices: [
          for (final s in ['1', '4', '5', '6'])
            invoice('s$s', status: s, due: ago(20)),
          invoice('zero', balance: 0, due: ago(20)),
          invoice('gone', due: ago(20), more: {'is_deleted': true}),
          invoice('today', due: monday),
          invoice('shut', clientId: 'shut', due: ago(20)),
        ],
        clients: [
          client('shut', more: {'archived_at': 1700000000}),
        ],
      );
      expect(brief.remind.rows, isEmpty);
      expect(brief.waiting, isEmpty);
      expect(brief.isQuiet, isTrue);
    });

    test('only the deposit is late: only the deposit counts', () {
      final brief = briefOf(
        invoices: [
          invoice(
            '1',
            balance: 1000,
            deposit: 200,
            depositDue: ago(10),
            due: ahead(20),
          ),
        ],
      );
      final row = brief.lead!;
      expect(row.amount, d('200'));
      expect(row.depositOnly, isTrue);
      expect(row.daysLate, 10);
      expect(brief.lateInAll, BriefMoney(d('200')));
      // The Past Due list would say 1,000.
      expect(brief.lateInAllLinks, isFalse);
      // Its other part is not "falling due" as well.
      expect(brief.due.rows, isEmpty);
    });

    test('a deposit and the rest both late: the whole of it, from the first '
        'date', () {
      final row = briefOf(
        invoices: [
          invoice(
            '1',
            balance: 1000,
            deposit: 200,
            depositDue: ago(30),
            due: ago(5),
          ),
        ],
      ).lead!;
      expect(row.amount, d('1000'));
      expect(row.daysLate, 30);
      expect(row.depositOnly, isFalse);
    });

    test('a deposit already paid is not late', () {
      final brief = briefOf(
        invoices: [invoice('1', depositDue: ago(10), due: ahead(5))],
      );
      expect(brief.remind.rows, isEmpty);
      expect(brief.due.rows.single.amount, d('100'));
    });

    test('mixed currencies: oldest first, and no totals', () {
      final brief = briefOf(
        invoices: [
          invoice('1', clientId: 'eur', balance: 9000, due: ago(5)),
          invoice('2', clientId: 'usd', balance: 1, due: ago(9)),
        ],
        clients: [
          client(
            'eur',
            more: {
              'settings': {'currency_id': '3'},
            },
          ),
        ],
      );
      expect(brief.remind.rows.map((r) => r.clientId), ['usd', 'eur']);
      expect(brief.remind.total, isNull);
      expect(brief.lateInAll, isNull);
    });

    test('a client this device does not hold has no known currency', () {
      final brief = briefOf(
        invoices: [invoice('1', due: ago(9))],
        change: (i) => i.having(clients: {}),
      );
      expect(brief.lead!.currencyId, isNull);
      expect(brief.lateInAll, isNull);
    });

    test('a list that may be missing some has no total and claims nothing', () {
      for (final known in [BriefKnown.partial, BriefKnown.unknown]) {
        final some = briefOf(
          change: (i) => i.having(
            invoices: BriefSource([invoice('1', due: ago(9))], known: known),
            clients: {'harbor': client('harbor')},
          ),
        );
        expect(some.remind.count, 1);
        expect(some.lateInAll, isNull);
        final none = briefOf(
          change: (i) => i.having(invoices: BriefSource([], known: known)),
        );
        expect(none.isQuiet, isFalse, reason: '$known');
      }
    });

    test('days late are those of the day it is about', () {
      final brief = briefOf(
        invoices: [invoice('1', due: ago(9))],
        day: ahead(2),
      );
      expect(brief.lead!.daysLate, 11);
    });

    test('credit and unapplied payments are said, never taken off', () {
      final row = briefOf(
        invoices: [invoice('1', due: ago(9))],
        clients: [
          client(
            'harbor',
            more: {'credit_balance': 30, 'payment_balance': '12.5'},
          ),
        ],
      ).lead!;
      expect(row.amount, d('100'));
      expect(row.credit, d('30'));
      expect(row.unapplied, d('12.5'));
      expect(row.needsReview, isTrue);
    });
  });

  group('late in all', () {
    test('counts those waiting too, and opens the list it equals', () {
      final brief = briefOf(
        invoices: [
          invoice('1', clientId: 'a', balance: 300, due: ago(9)),
          invoice('2', clientId: 'b', balance: 50, due: ago(1)),
        ],
      );
      expect(brief.remind.rows.map((r) => r.clientId), ['a']);
      expect(brief.waiting.map((r) => r.clientId), ['b']);
      expect(brief.lateInAll, BriefMoney(d('350')));
      expect(brief.lateInAllLinks, isTrue);
    });

    test('does not open a list that leaves an archived one out, or counts one '
        'this does not', () {
      final archived = briefOf(
        invoices: [
          invoice('1', due: ago(9), more: {'archived_at': 1700000000}),
        ],
      );
      expect(archived.lateInAll, BriefMoney(d('100')));
      expect(archived.lateInAllLinks, isFalse);
      final paidDeposit = briefOf(
        invoices: [
          invoice('1', due: ago(9)),
          invoice('2', depositDue: ago(9), due: ahead(9)),
        ],
      );
      expect(paidDeposit.lateInAllLinks, isFalse);
    });
  });

  group('waiting', () {
    test('one or two days late is too soon', () {
      for (final days in [1, 2]) {
        final brief = briefOf(invoices: [invoice('1', due: ago(days))]);
        expect(brief.remind.rows, isEmpty);
        final row = brief.waiting.single;
        expect(row.waiting, BriefWaitReason.grace);
        expect(row.daysLate, days);
        expect(row.backOn, ago(days).addDays(3));
      }
      final third = briefOf(invoices: [invoice('1', due: ago(3))]);
      expect(third.lead!.remindableSince, monday);
    });

    test('a reminder rests them seven days, whoever sent it', () {
      final byServer = invoice(
        '1',
        due: ago(20),
        more: {'reminder_last_sent': ago(3).toIso()},
      );
      final byHand = invoice(
        '1',
        due: ago(20),
        more: {'last_sent_date': ago(3).toIso()},
      );
      final here = {
        'invoice:1': SentReminder(
          template: 'reminder1',
          at: DateTime.utc(2026, 12, 25, 12),
        ),
      };
      for (final brief in [
        briefOf(invoices: [byServer]),
        briefOf(invoices: [byHand]),
        briefOf(
          invoices: [invoice('1', due: ago(20))],
          change: (i) => i.having(sends: here),
        ),
      ]) {
        final row = brief.waiting.single;
        expect(row.waiting, BriefWaitReason.reminded);
        expect(row.remindedOn, ago(3));
        expect(row.backOn, ahead(4));
        expect(row.fact, BriefFact.reminded);
      }
      final back = briefOf(invoices: [byServer], day: ahead(4));
      expect(back.lead!.remindableSince, ahead(4));
      expect(back.lead!.remindedOn, ago(3));
    });

    test('an email from before the due date is no reminder', () {
      final row = briefOf(
        invoices: [
          invoice('1', due: ago(5), more: {'last_sent_date': ago(5).toIso()}),
        ],
      ).lead!;
      expect(row.remindedOn, isNull);
      expect(row.fact, BriefFact.notReminded);
    });

    test('a reminder of one invoice rests the client, whatever else of theirs '
        'is late', () {
      MoneyBrief at(Date day, {BriefSend? second}) => briefOf(
        invoices: [
          invoice(
            '1',
            due: ago(20),
            more: {'reminder_last_sent': ago(2).toIso()},
          ),
          invoice('2', due: ago(9)),
        ],
        change: (i) => i.having(invoiceSends: {'2': ?second}),
        day: day,
      );
      final row = at(monday).waiting.single;
      expect(at(monday).remind.rows, isEmpty);
      expect(row.waiting, BriefWaitReason.reminded);
      expect(row.remindedOn, ago(2));
      expect(row.backOn, ahead(5));
      expect(row.amount, d('200'));
      expect(at(ahead(4)).remind.rows, isEmpty);
      // Back when the rest is over: that is the news, not the day the second
      // one became late enough.
      final back = at(ahead(5)).lead!;
      expect(back.remindableSince, ahead(5));

      // A queued one rests them too, and one that failed ends any rest.
      expect(
        at(monday, second: BriefSend.queued).waiting.single.waiting,
        BriefWaitReason.queued,
      );
      final failed = at(monday, second: BriefSend.notSent).lead!;
      expect(failed.send, BriefSend.notSent);
      expect(failed.toRemind.id, '2');
    });

    test('they rest until seven days after the last reminder', () {
      final row = briefOf(
        invoices: [
          for (final (id, days) in [('1', 5), ('2', 1)])
            invoice(
              id,
              due: ago(20),
              more: {'reminder_last_sent': ago(days).toIso()},
            ),
        ],
      ).waiting.single;
      expect(row.backOn, ahead(6));
    });

    test('one only just late, or left to an automatic reminder, hides no other '
        'that is late', () {
      final late = invoice('2', due: ago(9));
      final justLate = briefOf(
        invoices: [
          late,
          invoice('1', due: ago(1)),
        ],
      ).lead!;
      expect(justLate.toRemind.id, '2');
      final automatic = briefOf(
        invoices: [
          late,
          invoice(
            '1',
            due: ago(20),
            more: {'next_send_date': ahead(1).toIso()},
          ),
        ],
        change: (i) => i.having(remindersOn: true),
      ).lead!;
      expect(automatic.oldest.id, '1');
      expect(automatic.toRemind.id, '2');
    });

    test('a reminder is never from a day still to come: the server keeps the '
        "UTC one, in the Americas' evening already tomorrow", () {
      for (final field in ['last_sent_date', 'reminder_last_sent']) {
        final row = briefOf(
          invoices: [
            invoice('1', due: ago(20), more: {field: ahead(1).toIso()}),
          ],
        ).waiting.single;
        expect(row.remindedOn, monday, reason: field);
        expect(row.backOn, ahead(7), reason: field);
      }
    });

    test('the day of a send of this device is its own, not the UTC one the '
        'server gives the same one', () {
      // Tells the two apart west of Greenwich only.
      final sent = SentReminder(
        template: 'reminder1',
        at: DateTime.utc(2026, 12, 26, 2),
      );
      final row = briefOf(
        invoices: [
          invoice('1', due: ago(20), more: {'last_sent_date': '2026-12-26'}),
        ],
        change: (i) => i.having(sends: {'invoice:1': sent}),
      ).waiting.single;
      expect(row.remindedOn, sent.day);
    });

    test('an automatic reminder within three days is left to go out', () {
      Date? on(int days) => ahead(days);
      MoneyBrief at(int days, {bool remindersOn = true, Date day = monday}) =>
          briefOf(
            invoices: [
              invoice(
                '1',
                due: ago(20),
                more: {'next_send_date': on(days)!.toIso()},
              ),
            ],
            change: (i) => i.having(remindersOn: remindersOn),
            day: day,
          );
      final row = at(2).waiting.single;
      expect(row.waiting, BriefWaitReason.automaticReminder);
      expect(row.automaticOn, ahead(2));
      expect(row.backOn, ahead(9));
      expect(at(4).waiting, isEmpty);
      // The company sends none, or it should have gone out long ago.
      expect(at(2, remindersOn: false).waiting, isEmpty);
      expect(at(-5).waiting, isEmpty);
      // Sent by the day this is about.
      final later = at(1, day: ahead(3)).waiting.single;
      expect(later.waiting, BriefWaitReason.reminded);
      expect(later.remindedOn, ahead(1));
    });

    test('a client whose own reminders are off is not left to them', () {
      final brief = briefOf(
        invoices: [
          invoice(
            '1',
            due: ago(20),
            more: {'next_send_date': ahead(1).toIso()},
          ),
        ],
        clients: [
          client(
            'harbor',
            more: {
              'settings': {'send_reminders': false},
            },
          ),
        ],
        change: (i) => i.having(remindersOn: true),
      );
      expect(brief.waiting, isEmpty);
    });

    test('snoozed until a day, and back on it', () {
      MoneyBrief at(Date day) => briefOf(
        invoices: [invoice('1', due: ago(20))],
        change: (i) => i.having(snoozes: {'harbor': ahead(3)}),
        day: day,
      );
      expect(at(ahead(2)).waiting.single.waiting, BriefWaitReason.snoozed);
      expect(at(ahead(2)).waiting.single.backOn, ahead(3));
      expect(at(ahead(3)).lead!.remindableSince, ahead(3));
    });

    test('a queued reminder waits to be sent; a failed one is still to do', () {
      MoneyBrief send(BriefSend s) => briefOf(
        invoices: [
          invoice(
            '1',
            due: ago(20),
            more: {'reminder_last_sent': ago(1).toIso()},
          ),
        ],
        change: (i) => i.having(invoiceSends: {'1': s}),
      );
      final queued = send(BriefSend.queued).waiting.single;
      expect(queued.waiting, BriefWaitReason.queued);
      expect(queued.backOn, isNull);
      final failed = send(BriefSend.notSent).lead!;
      expect(failed.send, BriefSend.notSent);
    });
  });

  group('the fact', () {
    Map<String, dynamic> invited({
      String sent = '',
      String viewed = '',
      String error = '',
    }) => {
      'invitations': [
        {
          'id': 'i',
          'sent_date': sent,
          'viewed_date': viewed,
          'email_error': error,
        },
      ],
    };
    BriefClientRow of(Map<String, dynamic> more) => briefOf(
      invoices: [invoice('1', due: ago(20), more: more)],
    ).lead!;

    test('is the latest thing known', () {
      expect(of({}).fact, BriefFact.notReminded);
      expect(
        of(invited(sent: '2026-11-30 12:00:00')).fact,
        BriefFact.notOpened,
      );
      final viewed = of(
        invited(sent: '2026-11-30 12:00:00', viewed: '2026-12-12 12:00:00'),
      );
      expect(viewed.fact, BriefFact.viewed);
      expect(viewed.factOn, ago(16));
      final reminded = of({
        ...invited(viewed: '2026-12-12 12:00:00'),
        'reminder_last_sent': ago(10).toIso(),
      });
      expect(reminded.fact, BriefFact.reminded);
      expect(reminded.factOn, ago(10));
    });

    test('a call once reminded and a month late', () {
      BriefClientRow at(int days, {bool reminded = true}) => briefOf(
        invoices: [
          invoice(
            '1',
            due: ago(days),
            more: {if (reminded) 'reminder_last_sent': ago(10).toIso()},
          ),
        ],
      ).lead!;
      expect(at(30).callFirst, isTrue);
      expect(at(29).callFirst, isFalse);
      expect(at(60, reminded: false).callFirst, isFalse);
    });

    test('the next template follows the last one, wherever it was sent', () {
      final row = briefOf(
        invoices: [
          invoice('1', due: ago(30), more: {'reminder1_sent': ago(25).toIso()}),
        ],
        change: (i) => i.having(
          sends: {
            'invoice:1': SentReminder(
              template: 'reminder2',
              at: noon.subtract(const Duration(days: 15)),
            ),
          },
        ),
      ).lead!;
      expect(row.oldest.nextTemplate, 'reminder3');
    });
  });

  group('falling due', () {
    test('today to a week on, soonest first, a deposit on its own', () {
      final brief = briefOf(
        invoices: [
          invoice('week', due: ahead(7), balance: 70),
          invoice('later', due: ahead(8), balance: 1),
          invoice('today', due: monday, balance: 10),
          invoice(
            'dep',
            balance: 500,
            deposit: 100,
            depositDue: ahead(2),
            due: ahead(30),
            more: {'auto_bill_enabled': true},
          ),
        ],
      );
      expect(brief.due.rows.map((r) => r.number), ['today', 'dep', 'week']);
      final deposit = brief.due.rows[1];
      expect(deposit.amount, d('100'));
      expect(deposit.isDeposit, isTrue);
      expect(deposit.autoBill, isTrue);
      expect(brief.due.total, BriefMoney(d('180')));
      expect(brief.nextDue!.number, 'today');
    });

    test('the next due is known however far off', () {
      final brief = briefOf(invoices: [invoice('1', due: ahead(40))]);
      expect(brief.due.rows, isEmpty);
      expect(brief.nextDue!.dueOn, ahead(40));
    });
  });

  test('quotes: sent, open and ending within a week', () {
    final brief = briefOf(
      quotes: [
        quote('week', until: ahead(7)),
        quote('soon', until: ahead(1)),
        quote('later', until: ahead(8)),
        quote('over', until: ago(1)),
        quote('approved', until: ahead(1), status: '3'),
        quote('converted', until: ahead(1), more: {'invoice_id': 'x'}),
        quote('draft', until: ahead(1), status: '1'),
      ],
    );
    expect(brief.quotes.rows.map((q) => q.number), ['soon', 'week']);
    expect(brief.quotes.rows.first.daysLeft, 1);
    expect(brief.quotes.total, isNull);
    expect(brief.quotesSoon.map((q) => q.number), ['soon']);
  });

  group('ready to invoice', () {
    test('stopped billable time, marked expenses and approved quotes', () {
      final s = noon.millisecondsSinceEpoch ~/ 1000;
      final brief = briefOf(
        tasks: [
          task('t'),
          task('free', rate: 0),
          task('billed', more: {'invoice_id': 'x'}),
          task('running', log: '[[${s - 60},0,"",true]]'),
          task('unbillable', log: '[[${s - 9000},${s - 60},"",false]]'),
        ],
        expenses: [expense('e'), expense('not', toInvoice: false)],
        approved: [quote('q', status: '3', amount: 60)],
      );
      final row = brief.ready.rows.single;
      expect(row.hours, d('2.5'));
      expect(row.taskIds, ['t']);
      expect(row.expenseIds, ['e']);
      expect(row.quoteIds, ['q']);
      expect(row.money, BriefMoney(d('350')));
    });

    test('a quote whose project has its time here is not counted twice', () {
      final brief = briefOf(
        tasks: [
          task('t', more: {'project_id': 'p'}),
        ],
        approved: [
          quote('q', status: '3', amount: 60, more: {'project_id': 'p'}),
        ],
      );
      expect(brief.ready.rows.single.money, BriefMoney(d('250')));
    });

    test('Mondays and the last three working days of the month', () {
      const rules = MoneyBriefRules();
      final ready = [
        for (var day = 1; day <= 31; day++)
          if (rules.isReadyDay(Date(2026, 12, day))) day,
      ];
      expect(ready, [7, 14, 21, 28, 29, 30, 31]);
      final brief = briefOf(tasks: [task('t')], day: ago(5));
      expect(brief.readyDay, isFalse);
      expect(brief.ready.rows, isEmpty);
    });
  });

  group('payments', () {
    test('completed, net of refunds, from the last brief day to yesterday', () {
      final brief = briefOf(
        payments: [
          payment('fri', date: ago(3), amount: 100, refunded: 30, status: '5'),
          payment('sun', date: ago(1), amount: 50),
          payment('today', date: monday),
          payment('thu', date: ago(4)),
          payment('pending', date: ago(1), status: '1'),
          payment('back', date: ago(1), refunded: 100, status: '6'),
        ],
      );
      expect(brief.recorded.rows.map((p) => p.paymentId), ['sun', 'fri']);
      expect(brief.recorded.total, BriefMoney(d('120')));
    });

    test('a page that reaches back past the day holds them all', () {
      MoneyBrief with_(Date after) => briefOf(
        change: (i) => i.having(
          payments: BriefSource(
            [payment('sun', date: ago(1))],
            known: BriefKnown.partial,
            wholeAfter: after,
          ),
          clients: {'harbor': client('harbor')},
        ),
      );
      expect(with_(ago(9)).recorded.total, BriefMoney(d('100')));
      expect(with_(ago(3)).recorded.total, isNull);
    });
  });

  test('is plain, bounded JSON', () {
    final brief = briefOf(
      invoices: [
        for (var i = 0; i < 40; i++)
          invoice('$i', clientId: 'c$i', due: ago(10 + i)),
        invoice('due', due: ahead(1)),
      ],
      quotes: [quote('q', until: ahead(1))],
    );
    final json = jsonDecode(jsonEncode(brief.toJson())) as Map<String, dynamic>;
    expect(json['day'], '2026-12-28');
    final remind = json['remind'] as Map<String, dynamic>;
    expect(remind['count'], 40);
    expect(remind['rows'], hasLength(5));
    expect(remind['total'], {'amount': '4000', 'currency_id': ''});
  });

  test('a refresh in the background never moves a row', () {
    List<BriefClientRow> rows(Map<String, int> balances) => briefOf(
      invoices: [
        for (final e in balances.entries)
          invoice(e.key, clientId: e.key, balance: e.value, due: ago(9)),
      ],
    ).remind.rows;
    final next = rows({'a': 1, 'b': 9, 'c': 5});
    List<String> ids(List<BriefClientRow> r) => [for (final x in r) x.clientId];
    expect(ids(next), ['b', 'c', 'a']);
    expect(ids(keepBriefOrder(['a', 'gone', 'b'], next)), ['a', 'b', 'c']);
    expect(ids(keepBriefOrder([], next)), ['b', 'c', 'a']);
  });
}
