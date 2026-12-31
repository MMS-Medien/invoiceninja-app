import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/expenses/expense_split.dart' show emailsPaidVendor;
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/edit/entity_edit_field.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/in_date_field.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/payments/widgets/payment_type_picker_field.dart';
import 'package:admin/utils/formatting.dart';

/// The payment the Mark Paid bulk action records on every selected expense.
@immutable
class ExpensePayment {
  const ExpensePayment({
    required this.date,
    this.typeId = '',
    this.reference = '',
  });

  final Date date;
  final String typeId;
  final String reference;
}

/// The two steps of the expense list's Mark Paid bulk action: leave out the
/// expenses that are paid already ([preflight]), then ask for the payment
/// ([prepare]), whose dialog says how many were left out.
///
/// Built with its bulk action: one run calls both, in that order.
class MarkExpensesPaid {
  List<Expense> _unpaid = const [];
  int _leftOut = 0;

  /// The expenses of [eligible] to mark, or null when every one is paid.
  Future<List<Object?>?> preflight(
    BuildContext context,
    List<Object?> eligible,
  ) async {
    // The Paid badge's test, as React's `ExpenseStatus` has it: a payment
    // type on its own counts, so none is written over.
    final unpaid = [
      for (final e in eligible.cast<Expense>())
        if (!e.hasPaymentDetails) e,
    ];
    if (unpaid.isEmpty) {
      Notify.info(context, context.tr('expenses_already_paid'));
      return null;
    }
    _unpaid = unpaid;
    _leftOut = eligible.length - unpaid.length;
    return unpaid;
  }

  /// The payment to record, or null on cancel.
  Future<ExpensePayment?> prepare(BuildContext context) async {
    final services = context.read<Services>();
    final companyId = services.auth.currentCompanyId ?? '';
    // Resolved up front, so no field changes under the user.
    final formatter = await services.formatterFor(companyId);
    if (!context.mounted) return null;
    final company = await services.company.get(companyId);
    final emails = await _emailsVendors(
      services,
      companyId,
      notifies: company?.notifyVendorWhenPaid ?? false,
    );
    if (!context.mounted) return null;
    return showDialog<ExpensePayment>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (_) => MarkExpensesPaidDialog(
        companyId: companyId,
        formatter: formatter,
        count: _unpaid.length,
        leftOut: _leftOut,
        emailsVendors: emails,
        defaultPaymentTypeId: ExpenseEditViewModel.usablePaymentTypeId(
          company?.settings.defaultExpensePaymentTypeId,
        ),
      ),
    );
  }

  /// Whether the server emails any of their vendors, as it does for one
  /// expense saved as paid: with many at once that is worth saying first.
  Future<bool> _emailsVendors(
    Services services,
    String companyId, {
    required bool notifies,
  }) async {
    final ids = {
      for (final e in _unpaid)
        if (e.vendorId.isNotEmpty) e.vendorId,
    };
    if (!notifies || ids.isEmpty) return false;
    final byId = {
      for (final id in ids)
        id: await services.vendors.watch(companyId: companyId, id: id).first,
    };
    final today = Date.today();
    return _unpaid.any((e) {
      if (e.vendorId.isEmpty) return false;
      final vendor = byId[e.vendorId];
      // Not on the device: the server knows the vendor and may well email it.
      if (vendor == null) return true;
      return emailsPaidVendor(
        notifies: notifies,
        expense: e.copyWith(paymentDate: today),
        vendor: vendor,
      );
    });
  }
}

class MarkExpensesPaidDialog extends StatefulWidget {
  const MarkExpensesPaidDialog({
    super.key,
    required this.companyId,
    required this.count,
    this.leftOut = 0,
    this.emailsVendors = false,
    this.formatter,
    this.defaultPaymentTypeId = '',
  });

  final String companyId;
  final Formatter? formatter;

  /// How many expenses the payment goes on.
  final int count;

  /// How many of the selection are paid already.
  final int leftOut;

  /// The company has vendors emailed when their expense is paid, and one of
  /// these has a vendor to email.
  final bool emailsVendors;

  /// The company's default expense payment type, what one expense's own
  /// "Mark paid" starts with.
  final String defaultPaymentTypeId;

  @override
  State<MarkExpensesPaidDialog> createState() => _MarkExpensesPaidDialogState();
}

class _MarkExpensesPaidDialogState extends State<MarkExpensesPaidDialog> {
  late String _typeId = widget.defaultPaymentTypeId;
  Date _date = Date.today();
  String _reference = '';
  bool _submitting = false;

  /// What was typed for the date was no date, so the field went back to the
  /// last one. The next press says so and stays, rather than date every
  /// expense with a day nobody entered: on a desktop the press itself is what
  /// takes the focus, and the field has gone back before [_submit] runs.
  bool _dateRejected = false;
  bool _showDateError = false;

  Future<void> _submit() async {
    if (_submitting) return;
    _submitting = true;
    // A date still being typed commits when its field loses focus, and on
    // touch a tap on the button does not take it.
    FocusManager.instance.primaryFocus?.unfocus();
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    if (_dateRejected) {
      _dateRejected = _submitting = false;
      return;
    }
    Navigator.of(context).pop(
      ExpensePayment(
        date: _date,
        typeId: _typeId,
        reference: _reference.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: context.inTheme.ink3, fontSize: 13);
    final gap = SizedBox(height: InSpacing.md(context));
    return AlertDialog(
      title: Text(context.tr('mark_paid')),
      content: SizedBox(
        width: 380,
        child: FormSaveScope(
          onSubmit: _submit,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.count == 1
                      ? context.tr('expense_lines_one_expense')
                      : context.tr('expense_lines_n_expenses', {
                          'count': '${widget.count}',
                        }),
                  style: muted,
                ),
                if (widget.leftOut > 0)
                  Text(
                    context.tr('expenses_paid_left_out', {
                      'count': '${widget.leftOut}',
                    }),
                    style: muted,
                  ),
                if (widget.emailsVendors)
                  Text(
                    context.tr('expenses_paid_emails_vendors'),
                    style: muted.copyWith(color: context.inTheme.warningInk),
                  ),
                gap,
                InDateField(
                  value: _date.toDateTime(),
                  onChanged: (d) {
                    if (d == null) return;
                    setState(() {
                      _date = Date(d.year, d.month, d.day);
                      _dateRejected = _showDateError = false;
                    });
                  },
                  onRejected: () =>
                      setState(() => _dateRejected = _showDateError = true),
                  errorText: _showDateError
                      ? context.tr('date_not_read')
                      : null,
                  formatter: widget.formatter,
                  labelText: context.tr('payment_date'),
                  firstDate: DateTime(DateTime.now().year - 5),
                  lastDate: DateTime(DateTime.now().year + 10),
                ),
                gap,
                PaymentTypePickerField(
                  companyId: widget.companyId,
                  label: context.tr('payment_type'),
                  selectedId: _typeId,
                  onChanged: (id) => setState(() => _typeId = id),
                ),
                gap,
                EntityEditField(
                  label: context.tr('transaction_reference'),
                  initial: _reference,
                  onChanged: (v) => _reference = v,
                  autocorrect: false,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(context.tr('cancel')),
            ),
            SizedBox(width: InSpacing.md(context)),
            PrimaryDialogAction(
              label: context.tr('mark_paid'),
              // Enter in the reference field submits; in the date field it
              // goes to the next one, so no hint, and never by default: this
              // writes to every selected expense.
              autofocus: false,
              showEnterHint: false,
              onPressed: _submit,
            ),
          ],
        ),
      ],
    );
  }
}
