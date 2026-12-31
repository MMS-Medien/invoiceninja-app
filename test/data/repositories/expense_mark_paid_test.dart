// The expense list's Mark Paid bulk action (`ExpenseRepository.markPaid`):
// each expense goes as its own ordinary save, built on what the device holds
// at that moment, and a payment on record is never written over.

import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/data/services/expenses_api.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/ui/features/expenses/view_models/expense_list_view_model.dart';
import 'package:admin/ui/features/expenses/widgets/mark_expenses_paid_dialog.dart';

class _NoApi implements ExpensesApi {
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('network: ${i.memberName}');
}

void main() {
  late AppDatabase db;
  late ExpenseRepository repo;
  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = ExpenseRepository(db: db, api: _NoApi());
  });
  tearDown(() async => db.close());

  const lunch = ExpenseApi(
    id: 'e1',
    number: '0007',
    amount: '12.50',
    vendorId: 'v1',
    clientId: 'c1',
    categoryId: 'cat1',
    currencyId: '3',
    date: '2026-03-02',
    privateNotes: 'Lunch',
    customValue1: 'x',
    updatedAt: 100,
    createdAt: 50,
  );

  Future<Expense> local(String id) async =>
      (await repo.watch(companyId: 'co', id: id).first)!;

  Future<Expense> seed(ExpenseApi e) async {
    await repo.applyUpdateResponse(companyId: 'co', serverResponse: e);
    return local(e.id);
  }

  Future<List<OutboxRow>> rows() => db.outboxDao.pendingRowsForCompany('co');

  Future<bool> pay(String id) => repo.markPaid(
    companyId: 'co',
    id: id,
    paymentDate: const Date(2026, 3, 9),
    paymentTypeId: '1',
    transactionReference: 'CHQ 88',
  );

  test('writes the payment locally and queues the save an edit of that '
      'expense queues, changing nothing else', () async {
    final before = await seed(lunch);

    expect(await pay('e1'), isTrue);

    final after = await local('e1');
    expect(after.isDirty, isTrue);
    expect(
      after,
      before.copyWith(
        paymentDate: const Date(2026, 3, 9),
        paymentTypeId: '1',
        transactionReference: 'CHQ 88',
        isDirty: true,
      ),
    );
    final row = (await rows()).single;
    expect(row.mutationKind, MutationKind.update.wireName);
    expect(
      jsonDecode(row.payload),
      jsonDecode(
        jsonEncode(after.toApiJson(preserveTempId: true, forWire: true)),
      ),
    );
  });

  test('an edit still waiting to be sent goes along with the payment, '
      'even one the list has not shown yet', () async {
    final shown = await seed(lunch);
    await repo.save(
      companyId: 'co',
      expense: shown.copyWith(
        amount: Decimal.parse('99'),
        publicNotes: 'Fixed offline',
      ),
      original: shown,
    );

    expect(await pay('e1'), isTrue);

    final after = await local('e1');
    expect(after.amount, Decimal.parse('99'));
    expect(after.publicNotes, 'Fixed offline');
    // One save stands for both.
    final body = jsonDecode((await rows()).single.payload) as Map;
    expect('${body['amount']}', '99');
    expect(body['public_notes'], 'Fixed offline');
    expect(body['payment_date'], '2026-03-09');
    expect(body['transaction_reference'], 'CHQ 88');
  });

  test('a payment on record is never written over, and a deleted expense is '
      'left alone', () async {
    await seed(lunch.copyWith(id: 'dated', paymentDate: '2026-01-01'));
    await seed(lunch.copyWith(id: 'ref', transactionReference: 'old'));
    // What a recurring expense makes: the badge reads Paid for it.
    await seed(lunch.copyWith(id: 'typed', paymentTypeId: '9'));
    await seed(lunch.copyWith(id: 'gone', isDeleted: true));

    for (final id in ['dated', 'ref', 'typed', 'gone', 'unknown']) {
      expect(await pay(id), isFalse, reason: id);
    }

    expect(await rows(), isEmpty);
    expect((await local('dated')).paymentDate, const Date(2026, 1, 1));
    expect((await local('ref')).transactionReference, 'old');
    expect((await local('typed')).paymentTypeId, '9');
  });

  test('an expense created offline: the save waits for its create, and one '
      'whose create failed is sent again as a create', () async {
    final made = await repo.create(
      companyId: 'co',
      draft: Expense.fromApi(lunch.copyWith(id: '')),
    );
    final id = made.entity.id;

    expect(await pay(id), isTrue);
    expect(
      [for (final r in await rows()) r.mutationKind],
      [MutationKind.create.wireName, MutationKind.update.wireName],
    );

    final other = await repo.create(
      companyId: 'co',
      draft: Expense.fromApi(lunch.copyWith(id: '', number: 'taken')),
    );
    await db.outboxDao.markDead(
      id: other.outboxRowId,
      error: 'The number has already been taken.',
      statusCode: 422,
    );
    expect(await pay(other.entity.id), isTrue);
    final resent = [
      for (final r in await rows())
        if (r.entityId == other.entity.id) r,
    ].single;
    expect(resent.mutationKind, MutationKind.create.wireName);
    expect((jsonDecode(resent.payload) as Map)['payment_date'], '2026-03-09');
  });

  test('the list action runs once per expense and counts one paid while the '
      'dialog was open as failed', () async {
    await seed(lunch);
    await seed(lunch.copyWith(id: 'e2', number: '0008'));
    await seed(lunch.copyWith(id: 'e3', number: '0009', paymentTypeId: '9'));
    final vm = ExpenseListViewModel(
      repo: repo,
      companyId: 'co',
      navStateDao: db.navStateDao,
      userSettings: UserSettingsRepository(db: db),
    );
    addTearDown(vm.dispose);
    final action = vm.bulkActionById('mark_paid')!;
    expect(action.eligible(await local('e1')), isTrue);
    expect(
      action.eligible((await local('e1')).copyWith(isDeleted: true)),
      isFalse,
    );

    final result = await vm.applyBulkAction(
      action,
      ids: {'e1', 'e2', 'e3'},
      arg: const ExpensePayment(date: Date(2026, 3, 9), typeId: '1'),
    );

    expect(result.ok, 2);
    expect(result.failed, 1);
    expect({for (final r in await rows()) r.entityId}, {'e1', 'e2'});
    expect((await local('e2')).paymentTypeId, '1');
    expect((await local('e2')).number, '0008');
  });
}
