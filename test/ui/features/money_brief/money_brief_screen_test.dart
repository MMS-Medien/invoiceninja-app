// The page at /brief (docs/money-brief.md § The page).

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/money_brief_scheduler.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/money_brief/money_brief_memory.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/money_brief/views/money_brief_screen.dart';

import '../../../_support/record_screen_harness.dart';
import '../shell/_shell_test_helpers.dart';
import '_brief_server.dart';

const _acme = FakeCompany(id: 'co1', name: 'Acme', settings: briefSettings);
const _phone = Size(400, 2200);
const _wide = Size(1200, 1600);

Finder _money(String text) =>
    find.byWidgetPredicate((w) => w is LtrText && w.data == text);

Finder _menuOf(String key) => find.descendant(
  of: find.byKey(ValueKey(key)),
  matching: find.byIcon(Icons.more_vert),
);

void _brief(
  String description,
  Future<void> Function(WidgetTester tester, RecordScreen screen) body, {
  BriefServer Function()? server,
  FakeCompany company = _acme,
  List<FakeCompany> others = const [],
  Size size = _phone,
  Finder Function()? ready,
  Future<void> Function(Services services)? seed,
}) {
  final s = (server ?? designMorning)();
  recordScreenTest(
    description,
    seed: (services) async => seed?.call(services),
    screen: () => const MoneyBriefScreen(),
    ready: ready ?? () => find.text('3 clients to remind'),
    httpClient: s.client,
    company: company,
    otherCompanies: others,
    size: size,
    routed: true,
    body: body,
  );
}

/// The reminder left this device and the server took it.
Future<void> _reminded(Services s, String invoice) => s.moneyBrief.sent.set(
  ReminderSends.decode(s.moneyBrief.sent.value)
      .adding(
        companyId: 'co1',
        entity: 'invoice',
        id: invoice,
        sent: SentReminder(template: 'reminder1', at: DateTime.now()),
      )
      .encode(),
);

void main() {
  _brief('one client leads, and the rest of the day follows in order', (
    tester,
    screen,
  ) async {
    await screen.quiet();
    double y(String text) => tester.getTopLeft(find.text(text).first).dy;
    expect(find.textContaining('late in all'), findsOneWidget);
    expect(_money(r'$2,400.00'), findsOneWidget);
    final order = [
      '3 clients to remind',
      'Harbor Coffee',
      'Review reminder',
      'Also late',
      'Lakeside Dental',
      'Also today',
      'Due in the next 7 days',
      'Waiting',
      'Get this in the morning?',
    ].map(y).toList();
    expect(order, [...order]..sort());
    // Closed until opened.
    expect(find.text('Birchwood Homes'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('brief_waiting')));
    await tester.pump();
    expect(find.text('Birchwood Homes'), findsOneWidget);
    expect(find.text('2 days late · reminder from tomorrow'), findsOneWidget);
  });

  _brief('red is only how late the lead is', (tester, screen) async {
    await screen.quiet();
    final overdue = tester
        .element(find.byType(MoneyBriefScreen))
        .inTheme
        .overdue;
    final red = <String>[];
    void visit(InlineSpan span) => span.visitChildren((s) {
      if (s is TextSpan && s.style?.color == overdue && s.text != null) {
        red.add(s.text!);
      }
      return true;
    });
    for (final t in tester.widgetList<RichText>(find.byType(RichText))) {
      visit(t.text);
    }
    expect(red, ['18 days late']);
  });

  _brief('Review reminder reads the invoice again, then opens the reminder and '
      'comes back here', (tester, screen) async {
    await tester.tap(find.byKey(const ValueKey('brief_primary')));
    await screen.until(() => screen.location != '/', 'the email');
    final uri = Uri.parse(screen.location);
    expect(uri.path, '/invoices/i0142/email');
    expect(uri.queryParameters['template'], 'reminder1');
    expect(uri.queryParameters['from'], 'brief');
  });

  final paying = designMorning();
  _brief('paid meanwhile: said so, and no email', (tester, screen) async {
    paying.answer = (r) => r.url.path.endsWith('/invoices/i0142')
        ? jsonOk({
            'data': {
              ...invoiceJson('0142', harbor, amount: 2400, due: -18),
              'balance': 0,
              'status_id': '4',
              'updated_at': secondsAgo(),
            },
          })
        : null;
    paying.late.removeAt(0);
    await tester.tap(find.byKey(const ValueKey('brief_primary')));
    await screen.untilFound(find.text('2 clients to remind'), 'the new list');
    expect(screen.location, '/');
    expect(
      screen.services.toasts.toasts.map((e) => e.message),
      contains('Harbor Coffee has paid'),
    );
    await tester.pump(const Duration(seconds: 10));
  }, server: () => paying);

  _brief('a reminded client waits, and the next one moves up', (
    tester,
    screen,
  ) async {
    await _reminded(screen.services, 'i0142');
    await screen.untilFound(find.text('2 clients to remind'), 'the next one');
    await screen.quiet();
    expect(find.byKey(const ValueKey('brief_lead_lakeside')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('brief_waiting')));
    await tester.pump();
    expect(find.textContaining('Reminded today · returns'), findsOneWidget);
  });

  _brief('the last one reminded: the list ends, and says so', (
    tester,
    screen,
  ) async {
    for (final id in ['i0142', 'i0151', 'i0157', 'i0160']) {
      await _reminded(screen.services, id);
    }
    await screen.untilFound(find.text('All done for today'), 'the end');
    expect(
      find.text('3 clients reminded. They return here if still unpaid.'),
      findsOneWidget,
    );
  });

  _brief(
    'a quiet morning says what is next, and what came in',
    (tester, screen) async {
      await screen.quiet();
      expect(find.textContaining('Next due: Oak Street Yoga'), findsOneWidget);
      expect(find.text('Received since yesterday'), findsOneWidget);
    },
    server: () => designMorning()..late = [],
    seed: (s) async => s.moneyBrief.setPrefs(
      s.moneyBrief.prefs.copyWith(days: {1, 2, 3, 4, 5, 6, 7}),
    ),
    ready: () => find.text('No one to remind today'),
  );

  _brief('Snooze leaves a client alone until the day', (tester, screen) async {
    await tester.tap(_menuOf('brief_late_lakeside'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Snooze'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1 week'));
    await screen.untilFound(find.text('2 clients to remind'), 'one fewer');
    expect(find.byKey(const ValueKey('brief_late_lakeside')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('brief_waiting')));
    await tester.pump();
    expect(find.textContaining('Snoozed until'), findsOneWidget);

    await tester.tap(_menuOf('brief_waiting_lakeside'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('End snooze'));
    await screen.untilFound(find.text('3 clients to remind'), 'them back');
  });

  _brief('a phone row has a ⋮ and no more', (tester, screen) async {
    await screen.quiet();
    final row = find.byKey(const ValueKey('brief_late_lakeside'));
    expect(
      find.descendant(of: row, matching: find.byType(IconButton)),
      findsOneWidget,
    );
    await tester.tap(_menuOf('brief_late_lakeside'));
    await tester.pumpAndSettle();
    for (final label in ['Review reminder', 'Enter Payment', 'View Client']) {
      expect(
        find.widgetWithText(MenuItemButton, label, skipOffstage: false),
        findsOneWidget,
        reason: label,
      );
    }
  });

  _brief('wide: two columns that end level, an envelope on each row', (
    tester,
    screen,
  ) async {
    await screen.quiet();
    final row = find.byKey(const ValueKey('brief_late_lakeside'));
    expect(
      find.descendant(of: row, matching: find.byIcon(Icons.mail_outline)),
      findsOneWidget,
    );
    Rect card(String title) => tester.getRect(
      find
          .ancestor(of: find.text(title), matching: find.byType(Material))
          .first,
    );
    expect(card('Due in the next 7 days').bottom, card('Waiting').bottom);
    expect(card('Also today').top, card('Harbor Coffee').top);
  }, size: _wide);

  _brief('a row of several invoices opens the client, of one the invoice', (
    tester,
    screen,
  ) async {
    await tester.tap(find.text('Lakeside Dental').first);
    await tester.pumpAndSettle();
    expect(screen.location, startsWith('/clients/lakeside'));
  });

  _brief(
    'no permission to email: no reminder anywhere',
    (tester, screen) async {
      await screen.quiet();
      expect(find.text('Review reminder'), findsNothing);
      expect(find.byIcon(Icons.mail_outline), findsNothing);
      // Nor is it asked for: how much is late, and no message to turn on.
      expect(find.textContaining('to remind'), findsNothing);
      expect(find.text('Get this in the morning?'), findsNothing);
      await tester.tap(find.text('Lakeside Dental').first);
      await tester.pumpAndSettle();
      expect(screen.location, startsWith('/clients/lakeside'));
    },
    ready: () => find.text('5 past due'),
    company: const FakeCompany(
      id: 'co1',
      name: 'Acme',
      isOwner: false,
      isAdmin: false,
      permissions: 'view_invoice,view_client,view_quote,disable_emails',
      settings: briefSettings,
    ),
    size: _wide,
  );

  _brief(
    'who may not see clients is taken to the invoice',
    (tester, screen) async {
      await tester.tap(find.text('Lakeside Dental').first);
      await tester.pumpAndSettle();
      expect(screen.location, startsWith('/invoices/i0151'));
    },
    company: const FakeCompany(
      id: 'co1',
      name: 'Acme',
      isOwner: false,
      isAdmin: false,
      permissions: 'view_invoice,edit_invoice',
      settings: briefSettings,
    ),
  );

  _brief(
    'reminded and still unpaid after a month, with a number: call first',
    (tester, screen) async {
      await screen.untilFound(
        find.widgetWithText(FilledButton, 'Call'),
        'the call',
      );
      await tester.tap(_menuOf('brief_lead_harbor'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(MenuItemButton, 'Review reminder'),
        findsOneWidget,
      );
    },
    server: () => designMorning()
      ..late = [
        invoiceJson(
          '0142',
          harbor,
          amount: 2400,
          due: -40,
          more: {'reminder1_sent': day(-20), 'reminder_last_sent': day(-20)},
        ),
      ],
    seed: (s) => s.phoneActions.setTapToCall(true),
    ready: () => find.text('1 client to remind'),
  );

  _brief(
    'money of theirs not used yet: Review, not a reminder',
    (tester, screen) async {
      await screen.quiet();
      expect(find.widgetWithText(FilledButton, 'Review'), findsOneWidget);
      expect(find.textContaining('of credit to use'), findsOneWidget);
      // Never netted.
      expect(_money(r'$2,400.00'), findsOneWidget);
    },
    server: () => designMorning()
      ..late = [
        invoiceJson(
          '0142',
          clientJson('harbor', 'Harbor Coffee', credit: 50),
          amount: 2400,
          due: -18,
        ),
      ],
    ready: () => find.text('1 client to remind'),
  );

  final down = BriefServer()..down = true;
  _brief(
    'nothing loaded and no way to: said, with a Retry that works',
    (tester, screen) async {
      expect(find.textContaining('No one to remind'), findsNothing);
      final up = designMorning();
      down
        ..down = false
        ..late = up.late
        ..upcoming = up.upcoming;
      await tester.tap(find.text('Retry'));
      await screen.untilFound(find.text('3 clients to remind'), 'the brief');
    },
    server: () => down,
    ready: () => find.text('Retry'),
  );

  _brief('several companies: the header says which', (tester, screen) async {
    expect(find.textContaining('Acme · Updated'), findsOneWidget);
  }, others: const [FakeCompany(id: 'co2', name: 'Bravo')]);

  _brief('the offer goes for good when dismissed', (tester, screen) async {
    expect(MoneyBriefScheduler.offered, isTrue);
    await tester.tap(find.byKey(const ValueKey('brief_offer_hide')));
    await tester.pumpAndSettle();
    expect(find.text('Get this in the morning?'), findsNothing);
    expect(screen.services.moneyBrief.offerHidden.value, isTrue);
  });

  _brief('Turn on turns it on and goes to its settings', (
    tester,
    screen,
  ) async {
    await tester.tap(find.byKey(const ValueKey('brief_turn_on')));
    await screen.until(() => screen.location != '/', 'the settings');
    expect(screen.location, '/settings/device_settings/notifications');
    expect(screen.services.moneyBrief.prefs.on, isTrue);
  });

  _brief('a refresh keeps the order under a finger', (tester, screen) async {
    await screen.quiet();
    final hold = await tester.startGesture(
      tester.getCenter(find.text('Also late')),
    );
    await _bigger(screen);
    await screen.quiet();
    expect(find.byKey(const ValueKey('brief_lead_harbor')), findsOneWidget);
    await hold.up();
  }, server: () => _changing);

  _brief(
    'a reminder that failed says so, and opens the Outbox',
    (tester, screen) async {
      await tester.runAsync(() async {
        final s = screen.services;
        await s.invoices.refreshByIds(companyId: 'co1', ids: ['i0142']);
        await s.invoices.email(
          companyId: 'co1',
          id: 'i0142',
          template: 'reminder1',
        );
        await s.sync.flushNow(companyId: 'co1');
      });
      await screen.untilFound(find.text('Reminder not sent'), 'the failure');
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      expect(screen.location, '/sync/outbox');
    },
    server: () =>
        designMorning()
          ..answer = (r) => r.url.path.endsWith('/emails')
              ? http.Response('{"message":"No","errors":{"t":["No"]}}', 422)
              : null,
  );

  for (final scale in [1.0, 2.0]) {
    _brief('fits a small phone at text size $scale', (tester, screen) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await screen.quiet();
      expect(tester.takeException(), isNull);
    }, size: const Size(320, 3000));
  }
}

final _changing = designMorning();

/// Pine owes more than anyone by the next fetch.
Future<void> _bigger(RecordScreen screen) async {
  _changing.late.add(invoiceJson('0170', pine, amount: 9000, due: -60));
  await screen.tester.runAsync(() => screen.services.moneyBrief.refresh());
}
