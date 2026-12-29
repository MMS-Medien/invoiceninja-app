// The paperclip on a list row whose record has documents, on every list that
// had it in the old app, and payments: in the table without turning a column
// on, and on the phone row, which has no columns at all.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/credit_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/payment_api_model.dart';
import 'package:admin/data/models/api/product_api_model.dart';
import 'package:admin/data/models/api/project_api_model.dart';
import 'package:admin/data/models/api/purchase_order_api_model.dart';
import 'package:admin/data/models/api/quote_api_model.dart';
import 'package:admin/data/models/api/recurring_expense_api_model.dart';
import 'package:admin/data/models/api/recurring_invoice_api_model.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/api/vendor_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/credit.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/models/domain/product.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/purchase_order.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/domain/recurring_expense.dart';
import 'package:admin/data/models/domain/recurring_invoice.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/vendor.dart';
import 'package:admin/domain/columns/client_columns.dart';
import 'package:admin/domain/columns/credit_columns.dart';
import 'package:admin/domain/columns/expense_columns.dart';
import 'package:admin/domain/columns/invoice_columns.dart';
import 'package:admin/domain/columns/payment_columns.dart';
import 'package:admin/domain/columns/product_columns.dart';
import 'package:admin/domain/columns/project_columns.dart';
import 'package:admin/domain/columns/purchase_order_columns.dart';
import 'package:admin/domain/columns/quote_columns.dart';
import 'package:admin/domain/columns/recurring_expense_columns.dart';
import 'package:admin/domain/columns/recurring_invoice_columns.dart';
import 'package:admin/domain/columns/task_columns.dart';
import 'package:admin/domain/columns/vendor_columns.dart';
import 'package:admin/ui/core/list/documents_mark.dart';
import 'package:admin/ui/features/clients/widgets/client_list_tile.dart';
import 'package:admin/ui/features/credits/widgets/credit_list_tile.dart';
import 'package:admin/ui/features/expenses/widgets/expense_list_tile.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_list_tile.dart';
import 'package:admin/ui/features/payments/widgets/payment_list_tile.dart';
import 'package:admin/ui/features/products/widgets/product_list_tile.dart';
import 'package:admin/ui/features/projects/widgets/project_list_tile.dart';
import 'package:admin/ui/features/purchase_orders/widgets/purchase_order_list_tile.dart';
import 'package:admin/ui/features/quotes/widgets/quote_list_tile.dart';
import 'package:admin/ui/features/recurring_expenses/widgets/recurring_expense_list_tile.dart';
import 'package:admin/ui/features/recurring_invoices/widgets/recurring_invoice_list_tile.dart';
import 'package:admin/ui/features/tasks/widgets/kanban/kanban_card.dart';
import 'package:admin/ui/features/tasks/widgets/task_list_tile.dart';
import 'package:admin/ui/features/vendors/widgets/vendor_list_tile.dart';

import '../../features/shell/_shell_test_helpers.dart';

class _Case {
  const _Case(this.name, this.tile);
  final String name;
  final Widget Function(Map<String, dynamic> json, bool wide) tile;
}

final _cases = <_Case>[
  _Case('client', (json, wide) {
    final it = Client.fromApi(ClientApi.fromJson(json));
    return ClientListTile(
      client: it,
      columns: kAllClientColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      formatter: null,
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('vendor', (json, wide) {
    final it = Vendor.fromApi(VendorApi.fromJson(json));
    return VendorListTile(
      vendor: it,
      columns: kAllVendorColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      formatter: null,
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('product', (json, wide) {
    final it = Product.fromApi(ProductApi.fromJson(json));
    return ProductListTile(
      product: it,
      columns: kAllProductColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('project', (json, wide) {
    final it = Project.fromApi(ProjectApi.fromJson(json));
    return ProjectListTile(
      project: it,
      columns: kAllProjectColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('task', (json, wide) {
    final it = Task.fromApi(TaskApi.fromJson(json));
    return TaskListTile(
      task: it,
      columns: kAllTaskColumns.where((c) => c.labelKey != 'documents').toList(),
      companyId: 'co1',
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('invoice', (json, wide) {
    final it = Invoice.fromApi(InvoiceApi.fromJson(json));
    return InvoiceListTile(
      invoice: it,
      columns: kAllInvoiceColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('recurring_invoice', (json, wide) {
    final it = RecurringInvoice.fromApi(RecurringInvoiceApi.fromJson(json));
    return RecurringInvoiceListTile(
      recurringInvoice: it,
      columns: kAllRecurringInvoiceColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('quote', (json, wide) {
    final it = Quote.fromApi(QuoteApi.fromJson(json));
    return QuoteListTile(
      quote: it,
      columns: kAllQuoteColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('credit', (json, wide) {
    final it = Credit.fromApi(CreditApi.fromJson(json));
    return CreditListTile(
      credit: it,
      columns: kAllCreditColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('purchase_order', (json, wide) {
    final it = PurchaseOrder.fromApi(PurchaseOrderApi.fromJson(json));
    return PurchaseOrderListTile(
      purchaseOrder: it,
      columns: kAllPurchaseOrderColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('expense', (json, wide) {
    final it = Expense.fromApi(ExpenseApi.fromJson(json));
    return ExpenseListTile(
      expense: it,
      columns: kAllExpenseColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('recurring_expense', (json, wide) {
    final it = RecurringExpense.fromApi(RecurringExpenseApi.fromJson(json));
    return RecurringExpenseListTile(
      recurringExpense: it,
      columns: kAllRecurringExpenseColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      wide: wide,
      onTap: () {},
    );
  }),
  _Case('payment', (json, wide) {
    final it = Payment.fromApi(PaymentApi.fromJson(json));
    return PaymentListTile(
      payment: it,
      columns: kAllPaymentColumns
          .where((c) => c.labelKey != 'documents')
          .toList(),
      wide: wide,
      onTap: () {},
    );
  }),
];

Map<String, dynamic> _json({required int documents}) => {
  'id': 'r1',
  'number': '0012',
  'name': 'A record with a long enough name to need two lines on a phone',
  'display_name': 'Harbor Coffee',
  'product_key': 'widget',
  'description': 'Install the new tap',
  'documents': [
    for (var i = 0; i < documents; i++) {'id': 'd$i', 'name': 'file.pdf'},
  ],
};

void main() {
  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    required Size size,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fixture = await buildFixture(
      companies: const [FakeCompany(id: 'co1', name: 'Co')],
      currentCompanyId: 'co1',
      closeStreamsSynchronously: true,
    );
    addTearDown(fixture.dispose);
    await tester.pumpWidget(
      wrapWithShell(
        fixture.services,
        Theme(
          data: buildInTheme(InTheme.light),
          child: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: Material(child: ListView(children: [child])),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Finder clip() => find.byIcon(Icons.attach_file);

  for (final c in _cases) {
    testWidgets('${c.name}: the phone row', (tester) async {
      await pump(
        tester,
        c.tile(_json(documents: 2), false),
        size: const Size(390, 800),
      );
      expect(clip(), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Documents: 2')), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('${c.name}: the phone row at twice the text size', (
      tester,
    ) async {
      await pump(
        tester,
        c.tile(_json(documents: 1), false),
        size: const Size(390, 800),
        textScale: 2,
      );
      expect(clip(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('${c.name}: the table', (tester) async {
      await pump(
        tester,
        c.tile(_json(documents: 1), true),
        size: const Size(9000, 800),
      );
      expect(clip(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('${c.name}: none without documents', (tester) async {
      await pump(
        tester,
        c.tile(_json(documents: 0), false),
        size: const Size(390, 800),
      );
      expect(clip(), findsNothing);
    });
  }

  testWidgets('a board card', (tester) async {
    Task task(String id, int documents) => Task.fromApi(
      TaskApi.fromJson({..._json(documents: documents), 'id': id}),
    );
    await pump(
      tester,
      Column(
        children: [
          KanbanCard(task: task('t1', 1), companyId: 'co1'),
          KanbanCard(task: task('t2', 0), companyId: 'co1'),
        ],
      ),
      size: const Size(390, 800),
    );
    expect(clip(), findsOneWidget);
  });

  testWidgets('a long number gives way to the mark', (tester) async {
    await pump(
      tester,
      SizedBox(
        width: 80,
        child: DocumentsMark.after(
          count: 1,
          child: const Text(
            'A very long invoice number',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
      size: const Size(390, 800),
    );
    expect(clip(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
