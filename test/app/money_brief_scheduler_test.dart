// The morning message (docs/money-brief.md § The morning message), over the
// real services, a fake server and a fake notification centre.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/money_brief_scheduler.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/local_data_disposer.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/domain/money_brief/money_brief_memory.dart';
import 'package:admin/domain/money_brief/money_brief_schedule.dart';
import 'package:admin/domain/money_brief/money_brief.dart';

import '../_support/record_screen_harness.dart' show jsonOk, seedUsd;
import '../ui/features/money_brief/_brief_server.dart';
import '../ui/features/shell/_shell_test_helpers.dart';

typedef _Planned = ({DateTime at, String title, String payload});

class _Notifications extends Fake implements LocalNotifications {
  final Map<int, _Planned> planned = {};
  final Set<LocalNotificationChannel> channels = {};
  final List<int> cancelled = [];

  @override
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required String payload,
    String? category,
    LocalNotificationChannel channel = LocalNotificationChannel.timeTracking,
  }) async {
    planned[id] = (at: at, title: title, payload: payload);
    channels.add(channel);
  }

  @override
  Future<void> cancel(int id) async {
    planned.remove(id);
    cancelled.add(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late BriefServer server;
  late ShellFixture fixture;
  late Services services;
  late _Notifications notifications;
  late MoneyBriefScheduler scheduler;
  late int starts;
  late DateTime now;

  MoneyBriefScheduler make() => MoneyBriefScheduler(
    controller: services.moneyBrief,
    notifications: notifications,
    session: services.auth.session,
    alsoOn: ValueNotifier(0),
    wordsOf: (m) async => (
      title: m.hasNumbers ? '${m.brief.remind.count} to remind' : 'later',
      body: '',
    ),
    start: () async => starts++,
    dataChanges: const Stream.empty(),
    now: () => now,
  );

  setUp(() async {
    server = designMorning();
    fixture = await buildFixture(
      companies: const [
        FakeCompany(id: 'co1', name: 'Acme', settings: briefSettings),
      ],
      online: true,
      httpClient: server.client,
    );
    services = fixture.services;
    await seedUsd(services);
    notifications = _Notifications();
    starts = 0;
    final today = Date.today();
    // Before the time of today's message, whatever the clock says.
    now = DateTime(today.year, today.month, today.day, 6);
    scheduler = make();
    services.moneyBriefScheduler = scheduler;
    await services.moneyBrief.refresh();
  });

  tearDown(() async {
    scheduler.dispose();
    await fixture.dispose();
  });

  Future<void> on({Set<int> days = const {1, 2, 3, 4, 5, 6, 7}}) async {
    await services.moneyBrief.setPrefs(
      services.moneyBrief.prefs.copyWith(on: true, days: days),
    );
    await scheduler.idle;
  }

  test('off by default, and then nothing touches notifications', () async {
    scheduler.attach();
    await scheduler.idle;
    expect(services.moneyBrief.prefs.on, isFalse);
    expect(starts, 0);
    expect(notifications.planned, isEmpty);
    expect(notifications.cancelled, isEmpty);
  });

  test('on, the next morning is planned at the chosen time on its own '
      'channel, with the numbers of now', () async {
    scheduler.attach();
    await on();
    final first = notifications.planned[MoneyBriefScheduler.idFor(now)]!;
    expect(first.at, DateTime(now.year, now.month, now.day, 8));
    expect(first.title, '3 to remind');
    expect(first.payload, 'money_brief:co1');
    expect(notifications.channels, {LocalNotificationChannel.moneyBrief});
  });

  test('a later morning is planned only for someone new, without '
      'numbers', () async {
    scheduler.attach();
    await on();
    // Birchwood is 2 days late today, so 3 days late tomorrow.
    final second = notifications
        .planned[MoneyBriefScheduler.idFor(now.add(const Duration(days: 1)))]!;
    expect(second.at, DateTime(now.year, now.month, now.day + 1, 8));
    expect(second.title, 'later');
  });

  test('opening the brief first leaves today nothing to say', () async {
    scheduler.attach();
    await on();
    final inputs = await services.moneyBrief.load();
    await services.moneyBrief.seen(services.moneyBrief.build(inputs!));
    await scheduler.idle;
    expect(notifications.planned.values.map((p) => p.at.day), [
      DateTime(now.year, now.month, now.day + 1).day,
    ]);
  });

  test('a new time replaces the plan, and off takes it away', () async {
    scheduler.attach();
    await on();
    await services.moneyBrief.setPrefs(
      services.moneyBrief.prefs.copyWith(minutes: 9 * 60 + 30),
    );
    await scheduler.idle;
    expect(notifications.planned.values.first.at.hour, 9);
    await services.moneyBrief.setPrefs(
      services.moneyBrief.prefs.copyWith(on: false),
    );
    await scheduler.idle;
    expect(notifications.planned, isEmpty);
  });

  test('a message already shown stays until read, and the next takes an id of '
      'its own; the session takes both', () async {
    scheduler.attach();
    await on();
    final shown = MoneyBriefScheduler.idFor(now);
    expect(notifications.planned.keys, contains(shown));
    notifications.cancelled.clear();
    // Eight has passed and the app is opened.
    now = DateTime(now.year, now.month, now.day, 9);
    await scheduler.replan();
    expect(notifications.cancelled, isNot(contains(shown)));
    expect(notifications.planned[shown]!.at.hour, 8);
    expect(notifications.planned.length, greaterThan(1));
    // With no more to say, only what was still to come goes.
    server
      ..late = []
      ..upcoming = []
      ..quotes = [];
    await services.moneyBrief.refresh();
    await scheduler.replan();
    expect(notifications.planned.keys, [shown]);
    await services.auth.logout(data: LocalDataPolicy.keep);
    await scheduler.idle;
    expect(notifications.planned, isEmpty);
  });

  test('turning it off takes one already shown too', () async {
    scheduler.attach();
    await on();
    now = DateTime(now.year, now.month, now.day, 9);
    await scheduler.replan();
    await services.moneyBrief.setPrefs(
      services.moneyBrief.prefs.copyWith(on: false),
    );
    await scheduler.idle;
    expect(notifications.planned, isEmpty);
  });

  test('a plan of an earlier run goes when there is nothing to say any '
      'more', () async {
    scheduler.attach();
    await on();
    scheduler.dispose();
    server
      ..late = []
      ..upcoming = []
      ..quotes = [];
    await services.moneyBrief.refresh();
    scheduler = make();
    await scheduler.replan();
    expect(notifications.planned, isEmpty);
  });

  test('no two of the days one plan may hold share an id', () {
    for (var start = 0; start < 30; start++) {
      final ids = {
        for (var ahead = 0; ahead <= 14; ahead++)
          MoneyBriefScheduler.idFor(DateTime(2026, 12, 20 + start + ahead)),
      };
      expect(ids, hasLength(15));
      expect(MoneyBriefScheduler.ids, containsAll(ids));
    }
  });

  test('everything paid: the plan goes', () async {
    scheduler.attach();
    await on();
    server
      ..late = []
      ..upcoming = []
      ..quotes = [];
    await services.moneyBrief.refresh();
    await scheduler.replan();
    expect(notifications.planned, isEmpty);
  });

  test('every session end takes the messages, and what names clients, '
      'away', () async {
    scheduler.attach();
    await on();
    await services.moneyBrief.snooze('harbor', Date.today().addDays(3));
    await scheduler.idle;
    expect(notifications.planned, isNotEmpty);
    await services.auth.logout(data: LocalDataPolicy.destroy);
    await scheduler.idle;
    expect(notifications.planned, isEmpty);
    expect(services.moneyBrief.snoozed.value, isEmpty);
    expect(services.moneyBrief.messages.value, isEmpty);
  });

  test('a session end that keeps the data takes the messages too', () async {
    scheduler.attach();
    await on();
    await services.auth.logout(data: LocalDataPolicy.keep);
    await scheduler.idle;
    expect(notifications.planned, isEmpty);
  });

  // A refused token at launch ends the session before the shell is up.
  for (final data in LocalDataPolicy.values) {
    test('a session that ends with no shell up takes away what an earlier run '
        'planned ($data)', () async {
      await services.moneyBrief.setPrefs(
        services.moneyBrief.prefs.copyWith(on: true),
      );
      services.moneyBriefScheduler = null;
      final cancelled = <Object?>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(LocalNotifications.briefChannel, (
        call,
      ) async {
        if (call.method == 'cancel') {
          cancelled.add((call.arguments as Map)['id']);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          LocalNotifications.briefChannel,
          null,
        ),
      );
      await services.auth.logout(data: data);
      expect(cancelled, MoneyBriefScheduler.ids);
    });
  }

  test('a reminder this device sent is noted when it lands; another email '
      'is not', () async {
    server.answer = (r) => r.url.path.endsWith('/emails')
        ? jsonOk({'data': server.late.first})
        : null;
    await services.moneyBrief.repository.invoices.refreshByIds(
      companyId: 'co1',
      ids: ['i0142', 'i0160'],
    );
    Future<void> send(String id, String template) async {
      await services.invoices.email(
        companyId: 'co1',
        id: id,
        template: template,
      );
      await services.sync.flushNow(companyId: 'co1');
    }

    await send('i0160', 'invoice');
    await send('i0142', 'reminder1');
    await pumpEventQueue();
    final sent = ReminderSends.decode(
      services.moneyBrief.sent.value,
    ).forCompany('co1');
    expect(sent.keys.single, contains('i0142'));

    final brief = services.moneyBrief.build(
      (await services.moneyBrief.load())!,
    );
    expect(brief.remind.rows.map((r) => r.clientId), ['lakeside', 'pine']);
    expect(brief.waiting.map((r) => r.clientId), contains('harbor'));
  });

  test('a reminder in the Outbox is waiting, not sent', () async {
    server.answer = (r) => r.url.path.endsWith('/emails')
        ? throw const RequestNotSentException('offline')
        : null;
    await services.invoices.email(
      companyId: 'co1',
      id: 'i0142',
      template: 'reminder1',
    );
    final brief = services.moneyBrief.build(
      (await services.moneyBrief.load())!,
    );
    final harbor = brief.waiting.firstWhere((r) => r.clientId == 'harbor');
    expect(harbor.waiting, BriefWaitReason.queued);
    expect(harbor.remindedOn, isNull);
    expect(services.moneyBrief.sent.value, isEmpty);
  });

  test('news told survives a new plan: the same two mornings running say '
      'nothing the second time', () async {
    scheduler.attach();
    await on();
    // This morning's was shown, and tomorrow comes with nothing new but
    // Birchwood.
    now = DateTime(now.year, now.month, now.day, 12);
    await scheduler.replan();
    final log = BriefMessageLog.decode(services.moneyBrief.messages.value);
    expect(log.told['co1']!.keys, isNotEmpty);
    expect(
      notifications.planned.values.firstWhere((p) => p.at.isAfter(now)).at.day,
      now.add(const Duration(days: 1)).day,
    );
  });
}
