// The handover and the order of the money brief (docs/money-brief.md § The
// handover, § The order holds while the page is up).

import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/money_brief/money_brief_memory.dart';
import 'package:admin/ui/features/money_brief/view_models/money_brief_view_model.dart';

import '../../../_support/record_screen_harness.dart' show seedUsd;
import '../shell/_shell_test_helpers.dart';
import '_brief_server.dart';

void main() {
  late BriefServer server;
  late ShellFixture fixture;
  late Services services;
  late MoneyBriefViewModel vm;

  setUp(() async {
    server = designMorning();
    fixture = await buildFixture(
      companies: const [
        FakeCompany(id: 'co1', name: 'Acme', settings: briefSettings),
      ],
      httpClient: server.client,
    );
    services = fixture.services;
    await seedUsd(services);
    vm = MoneyBriefViewModel(
      controller: services.moneyBrief,
      settle: const Duration(milliseconds: 5),
      hold: const Duration(milliseconds: 60),
      sendWait: const Duration(milliseconds: 60),
    );
    await vm.show();
  });

  tearDown(() async {
    vm.dispose();
    await fixture.dispose();
  });

  Future<void> until(bool Function() done, String what) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(done(), isTrue, reason: 'waited for $what');
  }

  Future<void> sent(String invoice) => services.moneyBrief.sent.set(
    ReminderSends.decode(services.moneyBrief.sent.value)
        .adding(
          companyId: 'co1',
          entity: 'invoice',
          id: invoice,
          sent: SentReminder(template: 'reminder1', at: DateTime.now()),
        )
        .encode(),
  );

  /// Off to the email, [meanwhile], and back.
  Future<void> away(
    Future<void> Function() meanwhile, {
    BriefClientRow? about,
  }) async {
    vm.startReminding(about ?? vm.lead!);
    vm.onStage(false);
    await meanwhile();
    vm.onStage(true);
    await vm.show();
  }

  test('reminded: said on the button, and only then does the next one move '
      'up', () async {
    var told = 0;
    vm.onHandedOver = () => told++;
    await away(() => sent('i0142'));
    expect(vm.handover, BriefHandover.reminded);
    expect(vm.lead!.clientId, 'harbor');
    expect(vm.left, 2);
    expect(told, 0);
    await until(() => vm.handover == null, 'the handover');
    expect(vm.lead!.clientId, 'lakeside');
    expect(vm.done, (name: 'Harbor Coffee', queued: false));
    expect(told, 1);
  });

  test(
    'queued offline: it waits to be sent, and is never "reminded"',
    () async {
      final said = <BriefHandover?>{};
      vm.addListener(() => said.add(vm.handover));
      server.answer = (r) => r.url.path.endsWith('/emails')
          ? throw const RequestNotSentException('offline')
          : null;
      await away(
        () => services.invoices.email(
          companyId: 'co1',
          id: 'i0142',
          template: 'reminder1',
        ),
      );
      await until(() => vm.done != null, 'the end of it');
      expect(vm.done!.queued, isTrue);
      expect(said, contains(BriefHandover.queued));
      expect(said, isNot(contains(BriefHandover.reminded)));
      expect(vm.queued, 1);
      expect(vm.remindedToday, 0);
    },
  );

  test('the email closed without sending: nothing happened', () async {
    await away(() async {});
    expect(vm.handover, isNull);
    expect(vm.done, isNull);
    expect(vm.lead!.clientId, 'harbor');
  });

  /// Someone waiting already, for each of the reasons to.
  Future<void> closedWithout(BriefClientRow row) async {
    expect(row.waiting, isNotNull);
    final said = <BriefHandover?>{};
    void listen() => said.add(vm.handover);
    vm.addListener(listen);
    await away(() async {}, about: row);
    // Past the second look, and past the hold.
    await Future<void>.delayed(
      vm.notedWait + const Duration(milliseconds: 300),
    );
    vm.removeListener(listen);
    expect(said, {null});
    expect(vm.done, isNull);
    expect(vm.remindedToday, 0);
    expect(vm.lead!.clientId, 'harbor');
    expect(vm.rows.map((r) => r.clientId), isNot(contains(row.clientId)));
  }

  test('the email of someone waiting closed without sending: nothing happened '
      'either', () async {
    // Only just late.
    expect(vm.brief!.waiting.first.clientId, 'birch');
    await closedWithout(vm.brief!.waiting.first);
  });

  test('nor of someone snoozed, or reminded days ago', () async {
    await services.moneyBrief.snooze('pine', Date.today().addDays(3));
    server.late.add(
      invoiceJson(
        '0171',
        oak,
        amount: 90,
        due: -20,
        more: {'reminder_last_sent': day(-2)},
      ),
    );
    await vm.refresh();
    BriefClientRow of(String id) =>
        vm.brief!.waiting.firstWhere((r) => r.clientId == id);
    expect(of('pine').waiting, BriefWaitReason.snoozed);
    await closedWithout(of('pine'));
    expect(of('oak').waiting, BriefWaitReason.reminded);
    await closedWithout(of('oak'));
  });

  test('someone waiting is reminded when a reminder did go', () async {
    final birchwood = vm.brief!.waiting.first;
    await away(() => sent('i0163'), about: birchwood);
    expect(vm.handover, BriefHandover.reminded);
    await until(() => vm.done != null, 'the end of it');
    expect(vm.done, (name: 'Birchwood Homes', queued: false));
    expect(vm.lead!.clientId, 'harbor');
  });

  test('a change in the background keeps the order; a finished refresh '
      'works it out again', () async {
    server.late.add(invoiceJson('0170', pine, amount: 9000, due: -60));
    await services.moneyBrief.refresh();
    await until(
      () => vm.rows.any((r) => r.clientId == 'pine' && r.invoices.length == 2),
      'the change',
    );
    expect(vm.rows.map((r) => r.clientId), ['harbor', 'lakeside', 'pine']);
    await vm.refresh();
    expect(vm.lead!.clientId, 'pine');
  });

  test('a refresh that ends under a finger leaves the order', () async {
    server.late.add(invoiceJson('0170', pine, amount: 9000, due: -60));
    vm.touch(down: true);
    await vm.refresh();
    expect(vm.lead!.clientId, 'harbor');
    vm.touch(down: false);
    // Coming back to it is the next moment it may move.
    await vm.show();
    expect(vm.lead!.clientId, 'pine');
  });

  test('a failed refresh keeps what there is and says so', () async {
    server.down = true;
    await vm.refresh();
    expect(vm.failed, isTrue);
    expect(vm.lead!.clientId, 'harbor');
    expect(vm.nothingYet, isFalse);
  });
}
