// A new gateway joins the company's own gateway list on the server, which says
// so only in the next `/refresh`. The app adds it as soon as the create lands,
// or a company settings save in between would send the old list back and the
// new gateway would be offered to nobody.

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/company_gateway_api_model.dart';
import 'package:admin/data/repositories/company_gateway_repository.dart';
import 'package:admin/data/services/company_gateways_api.dart';

class _NoApi implements CompanyGatewaysApi {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<Map<String, dynamic>> settingsAfterCreate(
    Map<String, dynamic> settings,
  ) async {
    await db
        .into(db.companies)
        .insert(
          CompaniesCompanion.insert(
            id: 'co',
            name: 'Co',
            settings: jsonEncode(settings),
            permissions: '',
            accountId: 'acct',
            token: 'tok',
            updatedAt: 1700000000,
          ),
        );
    final repo = CompanyGatewayRepository(db: db, api: _NoApi());
    await repo.applyCreateResponse(
      companyId: 'co',
      tempId: 'tmp_1',
      serverResponse: const CompanyGatewayApi(id: 'newGateway'),
    );
    final row = await db.companiesDao.byId('co');
    return jsonDecode(row!.settings) as Map<String, dynamic>;
  }

  test(
    'a set list gains the new gateway, at the end; nothing else changes',
    () async {
      final after = await settingsAfterCreate({
        'company_gateway_ids': 'aaa,bbb',
        'name': 'Co',
        'unknown_to_us': 7,
      });
      expect(after, {
        'company_gateway_ids': 'aaa,bbb,newGateway',
        'name': 'Co',
        'unknown_to_us': 7,
      });
    },
  );

  test('a list that has it already is left alone', () async {
    final after = await settingsAfterCreate({
      'company_gateway_ids': 'aaa,newGateway',
    });
    expect(after['company_gateway_ids'], 'aaa,newGateway');
  });

  // Blank offers every gateway already, and '0' is a company that offers none.
  for (final csv in ['', '0', null]) {
    test('no list to join ($csv): unchanged', () async {
      final after = await settingsAfterCreate({'company_gateway_ids': csv});
      expect(after['company_gateway_ids'], csv);
    });
  }
}
