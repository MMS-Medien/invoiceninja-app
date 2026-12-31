// The offer to put the company's default tax on lines typed by hand
// (invoiceninja#13241, #10123, docs/default-line-tax-offer.md): when it shows,
// what it fills, and that it stays out of the way.

import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/invoice_status.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_type.dart';
import 'package:admin/ui/features/billing_shared/seed_billing_create_defaults.dart';
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/ui/features/invoices/widgets/edit/invoice_edit_layout.dart';

import '../../shell/_shell_test_helpers.dart';
import '_billing_edit_harness.dart';

typedef _Vm = BillingDocEditViewModel<BillingDocFields>;

Decimal d(String v) => Decimal.parse(v);

LineItem line(String notes, {String cost = '10'}) =>
    emptyLineItem().copyWith(notes: notes, cost: d(cost));

final _taxed = line('Taxed').copyWith(taxName1: 'Old', taxRate1: d('5'));

const _vat = {'tax_name1': 'VAT', 'tax_rate1': 20};

const _type = {
  BillingDoc.invoice: BillingDocType.invoice,
  BillingDoc.quote: BillingDocType.quote,
  BillingDoc.credit: BillingDocType.credit,
  BillingDoc.purchaseOrder: BillingDocType.purchaseOrder,
  BillingDoc.recurringInvoice: BillingDocType.recurringInvoice,
};

Future<ShellFixture> _fixture({
  Map<String, dynamic> settings = _vat,
  bool calculateTaxes = false,
  int taxRates = 0,
  int itemTaxRates = 1,
  bool comma = false,
  Map<String, dynamic>? quickbooks,
}) async {
  final fixture = await buildFixture(
    closeStreamsSynchronously: true,
    companies: [
      FakeCompany(id: kHarnessCompanyId, name: 'Co', settings: settings),
    ],
  );
  addTearDown(fixture.dispose);
  final db = fixture.db;
  await db
      .update(db.companies)
      .write(
        CompaniesCompanion(
          calculateTaxes: Value(calculateTaxes),
          enabledTaxRates: Value(taxRates),
          enabledItemTaxRates: Value(itemTaxRates),
          useCommaAsDecimalPlace: Value(comma),
          quickbooksJson: Value(
            quickbooks == null ? null : jsonEncode(quickbooks),
          ),
        ),
      );
  for (final (id, exempt, own) in [
    ('taxable', false, const <String, dynamic>{}),
    ('exempt', true, const <String, dynamic>{}),
    ('own_tax', false, {'tax_name1': 'TVA', 'tax_rate1': 10}),
  ]) {
    await db.clientDao.upsertAll([
      ClientsCompanion.insert(
        id: id,
        companyId: kHarnessCompanyId,
        updatedAt: 1,
        payload: jsonEncode({
          'id': id,
          'name': id,
          'is_tax_exempt': exempt,
          'settings': own,
        }),
        name: id,
        number: '',
        email: '',
        displayName: id,
        balance: '0',
      ),
    ]);
  }
  await db.vendorDao.upsertAll([
    VendorsCompanion.insert(
      id: 'exempt_vendor',
      companyId: kHarnessCompanyId,
      updatedAt: 1,
      payload: jsonEncode({
        'id': 'exempt_vendor',
        'name': 'Vendor',
        'is_tax_exempt': true,
      }),
      name: 'Vendor',
      number: '',
      idNumber: '',
      vatNumber: '',
      city: '',
      countryId: '',
      currencyId: '',
      phone: '',
      displayName: 'Vendor',
    ),
  ]);
  return fixture;
}

Future<void> _settle(WidgetTester tester) async {
  await settle(tester);
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 40)),
  );
  await settle(tester);
}

/// A new [doc], its defaults seeded as its edit screen seeds them.
Future<_Vm> _open(
  WidgetTester tester,
  ShellFixture fixture, {
  BillingDoc doc = BillingDoc.invoice,
  double width = 1440,
}) async {
  setWindow(tester, width);
  final mounted = buildLayout(doc, fixture.services, showPdfTab: width >= 600);
  addTearDown(mounted.vm.dispose);
  final vm = mounted.vm as _Vm;
  seedBillingCreateDefaults(
    settings: fixture.services.settings,
    companyId: kHarnessCompanyId,
    type: _type[doc]!,
    vm: vm,
    taxFacts: BillingTaxFacts.of(fixture.services, kHarnessCompanyId),
  );
  await tester.pumpWidget(wrapWithShell(fixture.services, mounted.layout));
  await _settle(tester);
  if (width < 1024) {
    await showTab(tester, tabBarLabels(tester).first.indexOf('Items'));
  }
  return vm;
}

Finder _add([String tax = 'VAT 20%']) =>
    find.widgetWithText(TextButton, 'Add $tax');

void _expectNoOffer() =>
    expect(find.textContaining('no tax', findRichText: true), findsNothing);

void main() {
  for (final doc in BillingDoc.values) {
    for (final width in [390.0, 900.0, 1440.0]) {
      testWidgets('${doc.name} at ${width.toInt()} px: offered, and filled on '
          'the untaxed lines alone', (tester) async {
        final fixture = await _fixture();
        final vm = await _open(tester, fixture, doc: doc, width: width);
        _expectNoOffer();

        vm.replaceLineItems([line('One'), _taxed]);
        await _settle(tester);
        expect(find.text('1 line has no tax'), findsOneWidget);

        vm.addLineItem(line('Two'));
        await _settle(tester);
        expect(find.text('2 lines have no tax'), findsOneWidget);

        await tester.tap(_add());
        await _settle(tester);
        final lines = vm.draft.lineItems;
        expect(lines[1], _taxed);
        for (final i in [0, 2]) {
          expect(lines[i].taxName1, 'VAT');
          expect(lines[i].taxRate1, d('20'));
          expect(lines[i].taxName2, '');
        }
        _expectNoOffer();
        await unmount(tester, fixture);
      });
    }
  }

  group('no offer', () {
    Future<void> expectQuiet(
      WidgetTester tester,
      ShellFixture fixture, {
      String clientId = '',
    }) async {
      final vm = await _open(tester, fixture);
      if (clientId.isNotEmpty) vm.setClientId(clientId);
      vm.replaceLineItems([line('One')]);
      await _settle(tester);
      _expectNoOffer();
      await unmount(tester, fixture);
    }

    testWidgets('while the company calculates taxes', (tester) async {
      await expectQuiet(tester, await _fixture(calculateTaxes: true));
    });
    testWidgets('while QuickBooks calculates taxes', (tester) async {
      await expectQuiet(
        tester,
        await _fixture(
          quickbooks: {
            'settings': {'automatic_taxes': true},
          },
        ),
      );
    });
    testWidgets('with document tax rates on', (tester) async {
      await expectQuiet(tester, await _fixture(taxRates: 1));
    });
    testWidgets('with line tax rates off', (tester) async {
      await expectQuiet(tester, await _fixture(itemTaxRates: 0));
    });
    testWidgets('with no default tax rate', (tester) async {
      await expectQuiet(tester, await _fixture(settings: const {}));
    });
    testWidgets('with a default only for a rate that is off', (tester) async {
      await expectQuiet(
        tester,
        await _fixture(settings: {'tax_name2': 'PST', 'tax_rate2': 7}),
      );
    });
    testWidgets('for a tax-exempt client', (tester) async {
      await expectQuiet(tester, await _fixture(), clientId: 'exempt');
    });

    testWidgets('for a tax-exempt vendor', (tester) async {
      final fixture = await _fixture();
      final vm = await _open(tester, fixture, doc: BillingDoc.purchaseOrder);
      vm.setVendorId('exempt_vendor');
      vm.replaceLineItems([line('One')]);
      await _settle(tester);
      _expectNoOffer();
      await unmount(tester, fixture);
    });

    testWidgets('for a tax-exempt client on a purchase order', (tester) async {
      final fixture = await _fixture();
      final vm = await _open(tester, fixture, doc: BillingDoc.purchaseOrder);
      vm.setClientId('exempt');
      vm.replaceLineItems([line('One')]);
      await _settle(tester);
      _expectNoOffer();
      await unmount(tester, fixture);
    });

    testWidgets('for a client not on this device', (tester) async {
      await expectQuiet(tester, await _fixture(), clientId: 'elsewhere');
    });

    testWidgets('on a line whose category is tax free', (tester) async {
      final fixture = await _fixture();
      final vm = await _open(tester, fixture);
      vm.replaceLineItems([
        for (final id in ['5', '6', '7', '8', '9', '10'])
          line(id).copyWith(taxCategoryId: id),
      ]);
      await _settle(tester);
      _expectNoOffer();
      await unmount(tester, fixture);
    });

    testWidgets('on a document that carries a tax of its own', (tester) async {
      final fixture = await _fixture();
      final vm = await _open(tester, fixture);
      vm.setTaxName1('GST');
      vm.setTaxRate1('5');
      vm.replaceLineItems([line('One')]);
      await _settle(tester);
      _expectNoOffer();
      await unmount(tester, fixture);
    });
  });

  testWidgets('QuickBooks connected, its automatic taxes off: offered', (
    tester,
  ) async {
    final fixture = await _fixture(
      quickbooks: {
        'settings': {'automatic_taxes': false},
      },
    );
    final vm = await _open(tester, fixture);
    vm.replaceLineItems([line('One')]);
    await _settle(tester);
    expect(_add(), findsOneWidget);
    await unmount(tester, fixture);
  });

  testWidgets("the client's own default is the one offered, and it follows the "
      'client', (tester) async {
    final fixture = await _fixture();
    final vm = await _open(tester, fixture);
    vm.replaceLineItems([line('One')]);
    vm.setClientId('exempt');
    await _settle(tester);
    _expectNoOffer();
    vm.setClientId('own_tax');
    await _settle(tester);
    expect(_add('TVA 10%'), findsOneWidget);
    vm.setClientId('taxable');
    await _settle(tester);
    expect(_add(), findsOneWidget);
    await unmount(tester, fixture);
  });

  testWidgets('every rate that is on and has a default is filled', (
    tester,
  ) async {
    final fixture = await _fixture(
      itemTaxRates: 2,
      comma: true,
      settings: {
        'tax_name1': 'GST',
        'tax_rate1': 5,
        'tax_name2': 'QST',
        'tax_rate2': 9.975,
        'tax_name3': 'Off',
        'tax_rate3': 1,
      },
    );
    final vm = await _open(tester, fixture);
    vm.replaceLineItems([line('One')]);
    await _settle(tester);
    await tester.tap(_add('GST 5%, QST 9,975%'));
    await _settle(tester);
    final filled = vm.draft.lineItems.single;
    expect((filled.taxName1, filled.taxRate1), ('GST', d('5')));
    expect((filled.taxName2, filled.taxRate2), ('QST', d('9.975')));
    expect((filled.taxName3, filled.taxRate3), ('', Decimal.zero));
    await unmount(tester, fixture);
  });

  testWidgets('a named 0% is a chosen tax; a name that says its rate is not '
      'said twice', (tester) async {
    var fixture = await _fixture(
      settings: {'tax_name1': 'Exempt', 'tax_rate1': 0},
    );
    var vm = await _open(tester, fixture);
    vm.replaceLineItems([line('One')]);
    await _settle(tester);
    await tester.tap(_add('Exempt 0%'));
    await _settle(tester);
    expect(vm.draft.lineItems.single.taxName1, 'Exempt');
    _expectNoOffer();
    await unmount(tester, fixture);

    fixture = await _fixture(
      settings: {'tax_name1': 'VAT 20%', 'tax_rate1': 20},
    );
    vm = await _open(tester, fixture);
    vm.replaceLineItems([line('One')]);
    await _settle(tester);
    expect(_add(), findsOneWidget);
    await unmount(tester, fixture);
  });

  testWidgets('dismissed, it stays away from this document', (tester) async {
    final fixture = await _fixture();
    final vm = await _open(tester, fixture);
    vm.replaceLineItems([line('One')]);
    await _settle(tester);
    await tester.tap(find.byTooltip('Dismiss'));
    await _settle(tester);
    _expectNoOffer();
    vm.addLineItem(line('Two'));
    await _settle(tester);
    _expectNoOffer();
    expect(vm.draft.lineItems.every((l) => l.taxName1.isEmpty), isTrue);
    await unmount(tester, fixture);
  });

  // Under the table on the desktop, pinned under the tab on a tablet.
  for (final width in [1440.0, 900.0]) {
    testWidgets('appearing while a line is typed at ${width.toInt()} px, it '
        'leaves the field alone', (tester) async {
      final fixture = await _fixture();
      final vm = await _open(tester, fixture, width: width);
      final cell = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == 'Description',
      );
      await tester.tap(cell.first);
      await tester.pump();
      final field = tester.state(
        find.descendant(of: cell.first, matching: find.byType(EditableText)),
      );
      final focused = FocusManager.instance.primaryFocus;
      await tester.enterText(cell.first, 'Design');
      await _settle(tester);
      expect(find.text('1 line has no tax'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus, same(focused));
      expect(field.mounted, isTrue);
      expect((field as EditableTextState).widget.focusNode.hasFocus, isTrue);

      // Typed on, and taken at once: nothing is lost.
      tester.testTextInput.enterText('Design work');
      await tester.pump();
      await tester.tap(_add());
      await _settle(tester);
      final filled = vm.draft.lineItems.where((l) => !l.isBlank).single;
      expect((filled.notes, filled.taxName1), ('Design work', 'VAT'));
      await unmount(tester, fixture);
    });
  }

  group('a saved invoice', () {
    Future<InvoiceEditViewModel> open(
      WidgetTester tester,
      ShellFixture fixture,
      Invoice saved,
    ) async {
      setWindow(tester, 1440);
      final vm = InvoiceEditViewModel(
        repo: fixture.services.invoices,
        companyId: kHarnessCompanyId,
        clientRequiredMessage: '',
        crossClientLineItemsMessage: '',
        partialInvalidMessage: '',
        existing: saved,
      );
      addTearDown(vm.dispose);
      await tester.pumpWidget(
        wrapWithShell(
          fixture.services,
          InvoiceEditLayout(vm: vm, showPdfTab: true),
        ),
      );
      await _settle(tester);
      return vm;
    }

    Invoice saved({InvoiceStatus status = InvoiceStatus.draft}) =>
        emptyInvoice().copyWith(
          id: 'inv1',
          clientId: 'taxable',
          statusId: status,
          date: Date(2020, 1, 1),
          lineItems: [line('Old one'), line('Old two')],
        );

    testWidgets('says nothing until a line is added or changed, and leaves '
        'the others untaxed', (tester) async {
      final fixture = await _fixture();
      final vm = await open(tester, fixture, saved());
      _expectNoOffer();
      vm.setPublicNotes('Thanks');
      vm.reorderLineItem(0, 2);
      await _settle(tester);
      _expectNoOffer();

      vm.addLineItem(line('New'));
      await _settle(tester);
      expect(find.text('1 line has no tax'), findsOneWidget);
      await tester.tap(_add());
      await _settle(tester);
      expect(vm.draft.lineItems.map((l) => l.taxName1), ['', '', 'VAT']);
      _expectNoOffer();
      await unmount(tester, fixture);
    });

    for (final (name, settings, invoice) in [
      (
        'locked by the company',
        {..._vat, 'lock_invoices': 'when_sent'},
        saved(status: InvoiceStatus.sent),
      ),
      ('locked by the server', _vat, saved().copyWith(isLocked: true)),
      ('deleted', _vat, saved().copyWith(isDeleted: true)),
    ]) {
      testWidgets('is offered nothing once it is $name', (tester) async {
        final fixture = await _fixture(settings: settings);
        final vm = await open(tester, fixture, invoice);
        vm.addLineItem(line('New'));
        await _settle(tester);
        _expectNoOffer();
        await unmount(tester, fixture);
      });
    }
  });

  test('a cell edit not committed yet is taxed too', () async {
    final fixture = await _fixture();
    final mounted = buildLayout(
      BillingDoc.invoice,
      fixture.services,
      showPdfTab: true,
    );
    addTearDown(mounted.vm.dispose);
    final vm = mounted.vm as _Vm;
    vm.addFlushHook(() => vm.replaceLineItems([line('Typed')]));
    vm.taxUntaxedLines({1: (name: 'VAT', rate: d('20'))});
    final filled = vm.draft.lineItems.single;
    expect((filled.notes, filled.taxName1), ('Typed', 'VAT'));
  });

  test('the lines are looked at once per change to them', () async {
    final fixture = await _fixture();
    final mounted = buildLayout(
      BillingDoc.invoice,
      fixture.services,
      showPdfTab: true,
    );
    addTearDown(mounted.vm.dispose);
    final vm = mounted.vm as _Vm;
    vm.replaceLineItems([line('One')]);
    final first = vm.untaxedLines;
    vm.setNumber('INV-1');
    expect(vm.untaxedLines, same(first));
    vm.addLineItem(line('Two'));
    expect(vm.untaxedLines, [0, 1]);
  });
}
