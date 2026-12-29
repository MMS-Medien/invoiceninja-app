// Where the money brief's figures come from (docs/money-brief.md § Where the
// figures come from): the dashboard's lists and this device's tables, merged.

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/domain/money_brief/money_brief.dart';

import '../../_support/record_screen_harness.dart' show jsonOk, seedUsd;
import '../../ui/features/money_brief/_brief_server.dart';
import '../../ui/features/shell/_shell_test_helpers.dart';

void main() {
  late BriefServer server;
  late ShellFixture fixture;
  late Services services;

  Future<void> open({FakeCompany? company}) async {
    fixture = await buildFixture(
      companies: [
        company ??
            const FakeCompany(id: 'co1', name: 'Acme', settings: briefSettings),
      ],
      httpClient: server.client,
    );
    services = fixture.services;
    await seedUsd(services);
  }

  setUp(() => server = designMorning());
  tearDown(() => fixture.dispose());

  Future<MoneyBrief> brief({bool refresh = true}) async {
    if (refresh) await services.moneyBrief.refresh();
    return services.moneyBrief.build((await services.moneyBrief.load())!);
  }

  Future<void> cache(List<String> ids) =>
      services.invoices.refreshByIds(companyId: 'co1', ids: ids);

  test('the morning of the design, from the lists alone', () async {
    await open();
    final b = await brief();
    expect(b.remind.known, BriefKnown.complete);
    expect(b.remind.rows.map((r) => r.clientId), [
      'harbor',
      'lakeside',
      'pine',
    ]);
    // Two days late is still in grace.
    expect(b.waiting.single.clientId, 'birch');
    expect(b.waiting.single.waiting, BriefWaitReason.grace);
    // Every late amount, Birchwood's too.
    expect(b.lateInAll!.amount, Decimal.fromInt(4565));
    expect(b.lateInAllLinks, isTrue);
    expect(b.due.total!.amount, Decimal.fromInt(1320));
    expect(b.recorded.total!.amount, Decimal.fromInt(1240));
    expect(b.quotes.rows.single.daysLeft, 1);
  });

  test('the widgets\' brief is the page\'s, for a company that is not open '
      'too, and none for a user who may not see invoices', () async {
    await open();
    await brief();
    final session = services.auth.session.value!;
    final mine = session.currentCompany!;
    final b = await services.moneyBrief.briefFor(session, mine);
    expect(b!.remind.rows.map((r) => r.clientId), [
      'harbor',
      'lakeside',
      'pine',
    ]);
    expect(b.remind.total!.amount, Decimal.fromInt(4180));
    AuthCompany other({required String permissions}) => AuthCompany(
      id: 'co2',
      name: 'Two',
      displayName: 'Two',
      permissions: permissions,
      isAdmin: false,
      isOwner: false,
      enabledModules: 0x7FFFFFFF,
    );
    final two = await services.moneyBrief.briefFor(
      session,
      other(permissions: 'view_invoice'),
    );
    expect(two!.companyId, 'co2');
    // Its own lists, none of which are here: unknown, not Acme's.
    expect(two.remind.known, BriefKnown.unknown);
    expect(
      await services.moneyBrief.briefFor(
        session,
        other(permissions: 'view_client'),
      ),
      isNull,
    );
  });

  test('nothing fetched and nothing cached is unknown, not zero', () async {
    await open();
    final b = await brief(refresh: false);
    expect(b.remind.known, BriefKnown.unknown);
    expect(b.isQuiet, isFalse);
    expect(b.lateInAll, isNull);
  });

  test('a longer list than was fetched has no total', () async {
    server.answer = (r) => r.url.queryParameters['overdue'] == 'true'
        ? listOf(server.late, total: 80)
        : null;
    await open();
    final b = await brief();
    expect(b.remind.known, BriefKnown.partial);
    expect(b.remind.rows, isNotEmpty);
    expect(b.lateInAll, isNull);
  });

  test('an invoice only this device holds counts, but its list is not known '
      'to be whole', () async {
    await open();
    await cache(['i0142']);
    final b = await brief(refresh: false);
    expect(b.remind.rows.single.clientId, 'harbor');
    expect(b.remind.known, BriefKnown.partial);
    expect(b.lateInAll, isNull);
  });

  test('paid elsewhere: off the server\'s whole list, off the brief, though '
      'the copy here still says unpaid', () async {
    await open();
    await cache(['i0142', 'i0160']);
    server.late.removeAt(0);
    final b = await brief();
    expect(b.remind.rows.map((r) => r.clientId), isNot(contains('harbor')));
    expect(b.lateInAll!.amount, Decimal.fromInt(2165));
  });

  test('a change not synced yet wins over the server\'s copy', () async {
    await open();
    await cache(['i0142']);
    final mine = (await services.invoices
        .watch(companyId: 'co1', id: 'i0142')
        .first)!;
    await services.invoices.save(
      companyId: 'co1',
      invoice: mine.copyWith(balance: Decimal.fromInt(900)),
    );
    final b = await brief();
    final harbor = b.remind.rows.firstWhere((r) => r.clientId == 'harbor');
    expect(harbor.amount, Decimal.fromInt(900));
  });

  test('a client in another currency: each in its own, no total', () async {
    final london = clientJson('london', 'London Ltd', currencyId: '2');
    server.late.add(invoiceJson('0200', london, amount: 10, due: -30));
    await open();
    final b = await brief();
    expect(b.lateInAll, isNull);
    // Mixed: the oldest first, not the largest.
    expect(b.remind.rows.first.clientId, 'london');
    expect(b.remind.rows.first.currencyId, '2');
  });

  test('a failed fetch keeps what there was, and says how old it is', () async {
    await open();
    final first = await brief();
    server.down = true;
    await expectLater(services.moneyBrief.refresh(), throwsA(anything));
    final b = await brief(refresh: false);
    expect(b.remind.count, first.remind.count);
    expect(b.asOf, first.asOf);
  });

  test('without permission for quotes and payments they are neither asked for '
      'nor shown', () async {
    await open(
      company: const FakeCompany(
        id: 'co1',
        name: 'Acme',
        isOwner: false,
        isAdmin: false,
        permissions: 'view_invoice,view_client',
        settings: briefSettings,
      ),
    );
    final b = await brief();
    expect(b.remind.count, 3);
    expect(b.quotes.known, BriefKnown.off);
    expect(b.recorded.known, BriefKnown.off);
    expect(
      server.asked.where(
        (r) =>
            // The app loads its lists' first page by itself; these two
            // are the brief's own.
            r.url.queryParameters['client_status'] == 'upcoming' ||
            r.url.queryParameters['sort'] == 'date|desc',
      ),
      isEmpty,
    );
  });

  test('a user who may not see invoices has no brief', () async {
    await open(
      company: const FakeCompany(
        id: 'co1',
        name: 'Acme',
        isOwner: false,
        isAdmin: false,
        permissions: 'view_client',
        settings: briefSettings,
      ),
    );
    expect(await services.moneyBrief.load(), isNull);
  });

  test('a reminder that failed is not sent, and keeps the client to '
      'remind', () async {
    server.answer = (r) => r.url.path.endsWith('/emails')
        ? http.Response('{"message":"No","errors":{"template":["No"]}}', 422)
        : null;
    await open();
    await services.moneyBrief.refresh();
    await cache(['i0142']);
    await services.invoices.email(
      companyId: 'co1',
      id: 'i0142',
      template: 'reminder1',
    );
    await services.sync.flushNow(companyId: 'co1');
    final b = await brief(refresh: false);
    expect(b.remind.rows.first.clientId, 'harbor');
    expect(b.remind.rows.first.send, BriefSend.notSent);
  });

  test('a reminder one person sent rests the client on another\'s device too, '
      'once last_sent_date is there: nothing of it is shared but the '
      'invoice', () async {
    // EmailController: an email sent by hand moves `last_sent_date` alone.
    server.answer = (r) {
      if (!r.url.path.endsWith('/emails')) return null;
      final now = DateTime.now().toUtc();
      final sent = {
        ...server.late.first,
        'last_sent_date': now.toIso8601String().substring(0, 19),
        'updated_at': now.millisecondsSinceEpoch ~/ 1000,
      };
      server.late[0] = sent;
      return jsonOk({'data': sent});
    };
    await open();
    await cache(['i0142']);
    expect((await brief()).lead!.clientId, 'harbor');

    final other = await buildFixture(
      companies: [
        const FakeCompany(id: 'co1', name: 'Acme', settings: briefSettings),
      ],
      httpClient: server.client,
    );
    addTearDown(other.dispose);
    final them = other.services;
    await them.invoices.refreshByIds(companyId: 'co1', ids: ['i0142']);
    await them.invoices.email(
      companyId: 'co1',
      id: 'i0142',
      template: 'reminder1',
    );
    await them.sync.flushNow(companyId: 'co1');
    expect(server.late.first['reminder_last_sent'], isNull);

    // Not fetched again yet: this device can't know.
    expect((await brief(refresh: false)).lead!.clientId, 'harbor');

    void rests(MoneyBrief b) {
      expect(services.moneyBrief.sent.value, isEmpty);
      expect(b.remind.rows.map((r) => r.clientId), isNot(contains('harbor')));
      final row = b.waiting.firstWhere((r) => r.clientId == 'harbor');
      expect(row.waiting, BriefWaitReason.reminded);
      expect(row.send, BriefSend.none);
    }

    // The invoice alone, as a `/refresh` brings it, then the list as well.
    await cache(['i0142']);
    rests(await brief(refresh: false));
    rests(await brief());
  });
}
