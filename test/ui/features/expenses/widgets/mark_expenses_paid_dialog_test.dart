// The expense list's Mark Paid prep dialog: today and the company's payment
// type by default, the paid expenses left out and counted, and nothing asked
// when every one is paid.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/company_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/vendor.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/data/models/value/payment_type.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/data/repositories/vendor_repository.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/expenses/widgets/mark_expenses_paid_dialog.dart';
import 'package:admin/utils/formatting.dart';

import '../../../../_localization_helper.dart';

class _Auth implements AuthRepository {
  @override
  ValueListenable<AuthSession?> get session =>
      ValueNotifier<AuthSession?>(null);
  @override
  String? get currentCompanyId => 'co';
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError(i.memberName.toString());
}

class _Companies implements CompanyRepository {
  _Companies(this.company);
  final Company company;
  @override
  Future<Company?> get(String companyId) async => company;
  @override
  Stream<Company?> watchCompany(String companyId) => Stream.multi((c) {
    c.add(company);
    c.close();
  });
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError(i.memberName.toString());
}

class _Statics implements StaticsRepository {
  @override
  Map<String, PaymentType> get paymentTypes => const {
    '1': PaymentType(id: '1', name: 'Bank Transfer'),
    '2': PaymentType(id: '2', name: 'Cash'),
  };
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError(i.memberName.toString());
}

class _Vendors implements VendorRepository {
  @override
  Stream<Vendor?> watch({required String companyId, required String id}) =>
      Stream.value(
        id == 'unknown'
            ? null
            : Vendor.fromApi(
                VendorApi(
                  id: id,
                  contacts: [
                    VendorContactApi(
                      id: 'k',
                      email: id == 'mail' ? 'ann@example.test' : '',
                      sendEmail: true,
                    ),
                  ],
                ),
              ),
      );
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError(i.memberName.toString());
}

class _Services implements Services {
  _Services(this.company);
  @override
  final VendorRepository vendors = _Vendors();
  @override
  final CompanyRepository company;
  @override
  final AuthRepository auth = _Auth();
  @override
  final StaticsRepository statics = _Statics();
  @override
  Future<Formatter> formatterFor(
    String companyId, {
    String? localeOverride,
  }) async => Formatter(
    currencies: const {},
    countries: const {},
    dateFormats: const {'X': DatetimeFormat(id: 'X', format: 'd MMM yyyy')},
    settings: const CompanyFormatSettings(
      currencyId: '1',
      countryId: '840',
      dateFormatId: 'X',
      useCommaAsDecimalPlace: false,
      showCurrencyCode: false,
      enableMilitaryTime: false,
      locale: '',
    ),
  );
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError(i.memberName.toString());
}

Expense _expense(
  String id, {
  String typeId = '',
  String paidOn = '',
  String vendorId = '',
}) => Expense.fromApi(
  ExpenseApi(
    id: id,
    paymentTypeId: typeId,
    paymentDate: paidOn,
    vendorId: vendorId,
  ),
);

void main() {
  late List<Object?>? kept;
  late Future<ExpensePayment?> result;

  Future<void> open(
    WidgetTester tester,
    List<Expense> selected, {
    String defaultType = '2',
    bool notifies = false,
  }) async {
    final flow = MarkExpensesPaid();
    final company = Company.fromApi(
      CompanyApi(
        id: 'co',
        notifyVendorWhenPaid: notifies,
        settings: {'default_expense_payment_type_id': defaultType},
      ),
    );
    await tester.pumpWidget(
      Provider<Services>.value(
        value: _Services(_Companies(company)),
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  kept = await flow.preflight(context, selected);
                  if (kept != null && context.mounted) {
                    result = flow.prepare(context);
                  }
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.tap(find.byType(PrimaryDialogAction));
    await tester.pumpAndSettle();
  }

  testWidgets('records today and the company payment type unless changed', (
    tester,
  ) async {
    await open(tester, [_expense('a'), _expense('b')]);

    expect(find.text('2 expenses'), findsOneWidget);
    expect(find.textContaining('left out'), findsNothing);
    await tester.enterText(find.byType(TextField).last, ' CHQ 88 ');
    await submit(tester);

    final payment = await result;
    expect(payment!.date, Date.today());
    expect(payment.typeId, '2');
    expect(payment.reference, 'CHQ 88');
  });

  testWidgets("the server's '0' default is no payment type", (tester) async {
    await open(tester, [_expense('a')], defaultType: '0');
    expect(find.text('1 expense'), findsOneWidget);
    await submit(tester);
    expect((await result)!.typeId, isEmpty);
  });

  testWidgets('a date still being typed is taken by the button', (
    tester,
  ) async {
    await open(tester, [_expense('a')]);
    await tester.enterText(
      find.descendant(
        of: find.byType(InDateField),
        matching: find.byType(TextField),
      ),
      '2026-03-09',
    );
    await submit(tester);
    expect((await result)!.date, const Date(2026, 3, 9));
  });

  testWidgets('a date that is no date is said, and records nothing', (
    tester,
  ) async {
    await open(tester, [_expense('a')]);
    final field = find.descendant(
      of: find.byType(InDateField),
      matching: find.byType(TextField),
    );
    for (final typed in ['31/2', '']) {
      await tester.enterText(field, typed);
      await submit(tester);
      expect(find.byType(AlertDialog), findsOneWidget, reason: typed);
      expect(find.textContaining("couldn't be read"), findsOneWidget);
    }
    await tester.enterText(field, '2026-03-09');
    await submit(tester);
    expect((await result)!.date, const Date(2026, 3, 9));
  });

  testWidgets('paid expenses are left out and counted, one with only a '
      'payment type included', (tester) async {
    await open(tester, [
      _expense('a'),
      _expense('b', typeId: '1'),
      _expense('c', paidOn: '2026-01-01'),
    ]);
    expect([for (final e in kept!.cast<Expense>()) e.id], ['a']);
    expect(find.text('Already paid, left out: 2'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await result, isNull);
  });

  testWidgets('says vendors are emailed only when one would be', (
    tester,
  ) async {
    final line = find.textContaining('Vendors will get an email');
    for (final (notifies, vendor, shown) in [
      (true, 'mail', true),
      (false, 'mail', false),
      (true, 'none', false),
      (true, 'unknown', true),
      (true, '', false),
    ]) {
      await open(tester, [_expense('a', vendorId: vendor)], notifies: notifies);
      expect(line, shown ? findsOneWidget : findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('all paid: says so and asks nothing', (tester) async {
    await open(tester, [_expense('b', typeId: '1')]);
    expect(kept, isNull);
    expect(find.byType(AlertDialog), findsNothing);
  });
}
