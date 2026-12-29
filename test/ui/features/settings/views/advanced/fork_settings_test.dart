import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/views/advanced/client_portal/client_portal_screen.dart';
import 'package:admin/ui/features/settings/views/advanced/e_invoice/e_invoice_body.dart';
import 'package:admin/ui/features/settings/views/advanced/e_invoice/e_invoice_view_model.dart';
import 'package:admin/ui/features/settings/widgets/overridable_dropdown_field.dart';
import 'package:admin/ui/features/settings/widgets/overridable_switch_field.dart';

import '../../../../../_localization_helper.dart';

/// Two settings of the MMS-Medien server fork: which contacts' documents a
/// portal contact sees (Client Portal), and whose email an e-invoice names as
/// the seller (E-Invoice). Each is set on its page and must reach the server
/// under its own key and in its own type.

class _FakeCompanyRepo implements CompanyRepository {
  final controller = StreamController<Company?>.broadcast();
  @override
  Stream<Company?> watchCompany(String companyId) => controller.stream;
  @override
  Future<void> refresh(String companyId) async {}
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeAuth implements AuthRepository {
  @override
  final ValueListenable<AuthSession?> session = ValueNotifier(
    const AuthSession(
      baseUrl: 'https://ninja.example.com',
      isHosted: false,
      accountId: 'acct',
      companies: [],
      currentCompanyId: _companyId,
      plan: '',
    ),
  );
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _FakeServices implements Services {
  @override
  final AuthRepository auth = _FakeAuth();
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

const _companyId = 'co';

void main() {
  late _FakeCompanyRepo repo;
  late EInvoiceViewModel vm;

  setUp(() {
    repo = _FakeCompanyRepo();
    vm = EInvoiceViewModel(repo: repo, companyId: _companyId);
  });
  tearDown(() async {
    vm.dispose();
    await repo.controller.close();
  });

  Future<void> pumpPage(
    WidgetTester tester,
    Widget page,
    CompanySettings settings,
  ) async {
    // The form is a lazy ListView: make room for every section.
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: MultiProvider(
          providers: [
            Provider<Services>.value(value: _FakeServices()),
            ChangeNotifierProvider<SettingsLevelController>(
              create: (_) => SettingsLevelController(),
            ),
            ChangeNotifierProvider<SettingsDraftHost>.value(value: vm),
          ],
          child: Scaffold(body: page),
        ),
      ),
    );
    await vm.load();
    repo.controller.add(Company(id: _companyId, settings: settings));
    await tester.pump();
  }

  Map<String, dynamic> sentSettings() =>
      vm.draft!.toApiJson()['settings'] as Map<String, dynamic>;

  testWidgets('Restrict to Contact starts off and is sent as a bool', (
    tester,
  ) async {
    await pumpPage(tester, const ClientPortalScreen(), const CompanySettings());

    final field = find.byWidgetPredicate(
      (w) =>
          w is OverridableSwitchField &&
          w.apiKey == 'client_portal_restrict_to_contact',
    );
    final toggle = find.descendant(of: field, matching: find.byType(Switch));
    expect(find.text('Restrict to Contact'), findsOneWidget);
    expect(tester.widget<Switch>(toggle).value, isFalse);

    await tester.tap(toggle);
    await tester.pump();

    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(sentSettings()['client_portal_restrict_to_contact'], isTrue);
  });

  final sellerEmail = find.byWidgetPredicate(
    (w) =>
        w is OverridableDropdownField<String> &&
        w.apiKey == 'e_invoice_seller_email',
  );

  testWidgets('the seller email defaults to the user and can be the company', (
    tester,
  ) async {
    await pumpPage(
      tester,
      const EInvoiceBody(),
      const CompanySettings(enableEInvoice: true),
    );

    expect(
      tester.widget<OverridableDropdownField<String>>(sellerEmail).value,
      'user',
    );
    await tester.tap(sellerEmail);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use Company Email').last);
    await tester.pumpAndSettle();

    expect(sentSettings()['e_invoice_seller_email'], 'company');
  });

  testWidgets('the seller email is hidden while e-invoicing is off', (
    tester,
  ) async {
    await pumpPage(tester, const EInvoiceBody(), const CompanySettings());

    expect(sellerEmail, findsNothing);
  });

  test('a bool the server sends as 1 or "1" still reads as on', () {
    for (final wire in [true, 1, '1', 'true']) {
      expect(
        CompanySettings.fromJsonLenient({
          'client_portal_restrict_to_contact': wire,
        }).clientPortalRestrictToContact,
        isTrue,
        reason: '$wire',
      );
    }
  });
}
