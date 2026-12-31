import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/company_gateway_api_model.dart';
import 'package:admin/data/models/domain/company_gateway.dart';
import 'package:admin/data/repositories/company_gateway_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/company_gateways_api.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/ui/features/gateways/view_models/company_gateway_edit_view_model.dart';
import 'package:admin/ui/features/gateways/widgets/edit/gateway_config_loader.dart';

import '../../../_localization_helper.dart';

const _config = '{"apiKey":"sk_1"}';

class _Api implements CompanyGatewaysApi {
  _Api(this.answer);
  final Future<String> Function() answer;
  int calls = 0;
  @override
  Future<CompanyGatewayItemApi> getForEdit(String id) async {
    calls++;
    return CompanyGatewayItemApi(
      data: CompanyGatewayApi(id: id, config: await answer()),
    );
  }

  @override
  Future<CompanyGatewayItemApi> get(String id, {Map<String, String>? query}) =>
      getForEdit(id);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _Services implements Services {
  @override
  final PasswordCache passwordCache = PasswordCache();
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  CompanyGatewayEditViewModel vmFor(_Api api, {String config = '{}'}) =>
      CompanyGatewayEditViewModel(
        repo: CompanyGatewayRepository(db: db, api: api),
        companyId: 'co',
        existing: CompanyGateway(id: 'gw', gatewayKey: 'k', config: config),
      );

  Future<Map<String, dynamic>> sent(CompanyGateway gateway) async {
    final repo = CompanyGatewayRepository(
      db: db,
      api: _Api(() async => _config),
    );
    await repo.save(companyId: 'co', gateway: gateway);
    final rows = await db.outboxDao.nextReady(companyId: 'co', now: 1 << 60);
    return jsonDecode(rows.single.payload) as Map<String, dynamic>;
  }

  for (final config in ['{}', '', ' {} ']) {
    test('an update leaves out a withheld config ("$config")', () async {
      final body = await sent(
        CompanyGateway(id: 'gw', gatewayKey: 'k', label: 'New', config: config),
      );
      expect(body.containsKey('config'), isFalse);
      expect(body['label'], 'New');
    });
  }

  test('an update sends a config it has', () async {
    final body = await sent(
      const CompanyGateway(id: 'gw', gatewayKey: 'k', config: _config),
    );
    expect(body['config'], _config);
  });

  test('credentials discarded with an edit are not sent by the next', () async {
    final repo = CompanyGatewayRepository(
      db: db,
      api: _Api(() async => _config),
    );
    await repo.save(
      companyId: 'co',
      gateway: const CompanyGateway(
        id: 'gw',
        gatewayKey: 'k',
        config: '{"apiKey":"discarded"}',
      ),
    );
    // What a discard does to the record: clean again, contents and all.
    await db.delete(db.outbox).go();
    await db
        .update(db.companyGateways)
        .write(const CompanyGatewaysCompanion(isDirty: Value(false)));
    await repo.refreshByIds(companyId: 'co', ids: ['gw']);
    final row = await repo.watchByRealId(companyId: 'co', id: 'gw').first;
    expect((await sent(row!.copyWith(label: 'New')))['config'], _config);
  });

  test('a new gateway is never withheld, and its create sends {}', () {
    const fresh = CompanyGateway(id: 'tmp_1', gatewayKey: 'k');
    expect(fresh.isConfigWithheld, isFalse);
    expect(fresh.toApiJson()['config'], '{}');
  });

  test(
    'fetching it leaves the form as clean, or as dirty, as it was',
    () async {
      final vm = vmFor(_Api(() async => _config));
      addTearDown(vm.dispose);
      expect(vm.configWithheld, isTrue);
      await vm.loadConfig();
      expect(vm.configWithheld, isFalse);
      expect(vm.draft.config, _config);
      expect(vm.isDirty, isFalse);

      final edited = vmFor(_Api(() async => _config));
      addTearDown(edited.dispose);
      edited.mutate((g) => g.copyWith(label: 'Mine'));
      await edited.loadConfig();
      expect(edited.isDirty, isTrue);
      expect(edited.draft.label, 'Mine');
      expect(edited.original!.config, _config);
    },
  );

  test('clearing the last field sends it blank, not an empty config', () async {
    final vm = vmFor(_Api(() async => _config));
    addTearDown(vm.dispose);
    await vm.loadConfig();
    vm.updateConfigField('apiKey', '');
    final body = await sent(vm.draft);
    expect(jsonDecode(body['config'] as String), {'apiKey': ''});
  });

  test('clearing one of several fields sends it blank, and the rest', () async {
    const config = '{"apiKey":"k","secret":"s"}';
    final vm = vmFor(_Api(() async => config));
    addTearDown(vm.dispose);
    await vm.loadConfig();
    vm.updateConfigField('secret', '');
    final body = await sent(vm.draft);
    expect(jsonDecode(body['config'] as String), {'apiKey': 'k', 'secret': ''});
  });

  test('a config that really is empty shows the form', () async {
    final vm = vmFor(_Api(() async => '{}'));
    addTearDown(vm.dispose);
    await vm.loadConfig();
    expect(vm.configWithheld, isFalse);
  });

  testWidgets('it asks on opening; a password only once Show is pressed', (
    tester,
  ) async {
    final services = _Services();
    final api = _Api(() async {
      final pw = services.passwordCache.read();
      if (pw == 'right') return _config;
      if (pw == null) throw const PasswordRequiredException();
      services.passwordCache.clear();
      throw PasswordRequiredException.refused(wrongPassword: true);
    });
    final vm = vmFor(api);
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: services,
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: ListenableBuilder(
              listenable: vm,
              builder: (_, _) => vm.configWithheld
                  ? GatewayConfigLoader(vm: vm)
                  : const Text('FORM'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(api.calls, 1);
    expect(find.byType(AlertDialog), findsNothing);

    Future<void> type(String password) async {
      await tester.enterText(find.byType(TextField), password);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byKey(const ValueKey('gateway_config_show')));
    await tester.pumpAndSettle();
    await type('wrong');
    expect(find.byType(AlertDialog), findsOneWidget, reason: 'asks again');
    await type('right');
    expect(find.text('FORM'), findsOneWidget);
    expect(vm.isDirty, isFalse);
  });

  testWidgets('a failure says why and offers Retry', (tester) async {
    var fail = true;
    final vm = vmFor(
      _Api(() async {
        if (fail) throw const NetworkException('No connection');
        return _config;
      }),
    );
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      Provider<Services>.value(
        value: _Services(),
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Scaffold(
            body: ListenableBuilder(
              listenable: vm,
              builder: (_, _) => GatewayConfigLoader(vm: vm),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('No connection'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(vm.draft.config, _config);
  });
}
