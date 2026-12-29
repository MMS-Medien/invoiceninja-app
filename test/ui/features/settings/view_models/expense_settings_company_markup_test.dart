// The user's own default markup never goes before the company's is really
// there: "Use for everyone" clears it only once the server holds the
// company's (`ExpenseSettingsViewModel`).

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/data/services/companies_api.dart';
import 'package:admin/ui/features/settings/view_models/expense_settings_view_model.dart';

class _FakeCompaniesApi implements CompaniesApi {
  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _FakeUserSettings implements UserSettingsRepository {
  String? own = '10';

  @override
  Future<Map<String, dynamic>?> getSettings(String companyId) async => {
    'flutter_expense_billing': {'markup': ?own},
  };

  @override
  Future<bool> patchSettings({
    required String companyId,
    required Map<String, Object?> patch,
  }) async {
    own = patch['flutter_expense_billing.markup'] as String?;
    return true;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

/// A company, an outbox of one, and a server that drops the setting on a free
/// plan.
class _Repo extends CompanyRepository {
  _Repo({required super.db, required this.stored})
    : super(api: _FakeCompaniesApi());

  Company stored;
  bool online = true;
  bool freePlan = false;
  bool queued = false;
  final _rows = StreamController<Company?>.broadcast();

  @override
  Stream<Company?> watchCompany(String companyId) {
    Future.microtask(() => _rows.add(stored));
    return _rows.stream;
  }

  @override
  Future<void> refresh(String companyId) async {}

  @override
  Future<void> updateCompany({
    required Company draft,
    Map<String, dynamic>? extraOutboxPayload,
  }) async {
    emit(draft);
    queued = true;
  }

  void emit(Company company) => _rows.add(stored = company);

  @override
  Future<bool> hasUnacceptedEdit(String companyId) async => queued;

  @override
  Future<Company?> get(String companyId) async => stored;

  Future<void> drain() async {
    if (!online || !queued) return;
    queued = false;
    if (freePlan) {
      emit(
        stored.copyWith(
          rawSettings: {...stored.rawSettings, 'default_expense_markup': 0},
        ),
      );
    }
  }
}

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<(ExpenseSettingsViewModel, _Repo, _FakeUserSettings)> open(
    Map<String, dynamic> settings,
  ) async {
    final repo = _Repo(
      db: db,
      stored: Company(id: 'co1', rawSettings: settings),
    );
    final user = _FakeUserSettings();
    final vm = ExpenseSettingsViewModel(
      repo: repo,
      companyId: 'co1',
      sendNow: repo.drain,
      userSettings: user,
    );
    addTearDown(vm.dispose);
    await vm.load();
    await pumpEventQueue();
    return (vm, repo, user);
  }

  test(
    'Use for everyone: the company gets it, then the user\'s own goes',
    () async {
      final (vm, repo, user) = await open({'default_expense_markup': 0});
      expect('${vm.ownPercentInUse}', '10');
      vm.useOwnPercentForEveryone();
      expect(vm.isDirty, isTrue);
      expect(user.own, '10');
      expect(await vm.save(), isNotNull);
      await pumpEventQueue();
      expect(repo.stored.rawSettings['default_expense_markup'], 10);
      expect(user.own, isNull);
      expect(vm.isDirty, isFalse);
    },
  );

  test('offline, the user\'s own stays behind the company\'s', () async {
    final (vm, repo, user) = await open({'default_expense_markup': 0});
    repo.online = false;
    vm.useOwnPercentForEveryone();
    expect(await vm.save(), isNotNull);
    expect(user.own, '10');
    expect(vm.ownPercentInUse, isNull);
  });

  test(
    'a plan that cannot save it says so and leaves the user\'s own',
    () async {
      final (vm, repo, user) = await open({'default_expense_markup': 0});
      repo.freePlan = true;
      vm.useOwnPercentForEveryone();
      expect(await vm.save(), isNull);
      expect(vm.submitNeedsPaidPlan, isTrue);
      expect(user.own, '10');
      expect(vm.markupText, '10');
    },
  );

  test(
    'filled, then emptied again before Save: the user\'s own stays',
    () async {
      final (vm, _, user) = await open({'default_expense_markup': 0});
      vm.useOwnPercentForEveryone();
      vm.setMarkupText('');
      expect(vm.isDirty, isFalse);
      vm.setMinimumText('5');
      vm.updateCompany((c) => c.copyWith(markExpensesPaid: true));
      expect(await vm.save(), isNotNull);
      expect(user.own, '10');
      expect('${vm.ownPercentInUse}', '10');
    },
  );

  test('Discard and its Undo cover the filled value and the removal', () async {
    final (vm, _, user) = await open({'default_expense_markup': 0});
    vm.useOwnPercentForEveryone();
    final shared = vm.draftSnapshot()!;
    vm.reset();
    expect(vm.markupText, '');
    expect(vm.isDirty, isFalse);
    expect(vm.ownPercentInUse, isNotNull);
    vm.removeOwnPercent();
    expect(vm.isDirty, isTrue);
    expect(vm.ownPercentInUse, isNull);
    vm.reset();
    expect(vm.ownPercentInUse, isNotNull);
    vm.restoreDraftSnapshot(shared);
    expect(vm.markupText, '10');
    expect(await vm.save(), isNotNull);
    expect(user.own, isNull);
  });

  test('typing the saved value back is no change, whatever its form', () async {
    final (vm, repo, _) = await open({'default_expense_markup': '10.00'});
    vm.setMarkupText('12');
    expect(vm.isDirty, isTrue);
    vm.setMarkupText('10');
    expect(vm.isDirty, isFalse);
    expect(vm.markupText, '10');
    // A value that arrives from another user shows, over text that is no
    // longer an edit.
    repo.emit(
      repo.stored.copyWith(rawSettings: {'default_expense_markup': '15'}),
    );
    await pumpEventQueue();
    expect(vm.markupText, '15');
  });

  test(
    'text left invalid when the setting arrives holds nothing back',
    () async {
      final (vm, repo, user) = await open(const {});
      vm.setMarkupText('abc');
      expect(vm.markupValid, isFalse);
      repo.emit(
        const Company(id: 'co1', rawSettings: {'default_expense_markup': 0}),
      );
      await pumpEventQueue();
      expect(vm.markupValid, isTrue);
      vm.setMarkupText('8');
      expect(await vm.save(), isNotNull);
      expect(repo.stored.rawSettings['default_expense_markup'], 8);
      expect(user.own, '10');
    },
  );

  test('the setting arriving while the page is open: nothing typed is '
      'written to the company', () async {
    final (vm, repo, user) = await open(const {});
    expect(vm.companyHasPercent, isFalse);
    vm.setMarkupText('7');
    vm.setMinimumText('5');
    expect(repo.stored.rawSettings, isEmpty);
    expect(await vm.save(), isNotNull);
    expect(user.own, '7');
    expect(repo.stored.rawSettings, isEmpty);
    repo.emit(
      const Company(id: 'co1', rawSettings: {'default_expense_markup': 0}),
    );
    await pumpEventQueue();
    expect(vm.companyHasPercent, isTrue);
    expect(vm.markupText, '');
    expect('${vm.ownPercentInUse}', '7');
  });
}
