import 'package:decimal/decimal.dart';
import 'package:flutter/widgets.dart';

import 'package:admin/app/expense_lines_pref.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/domain/expense_invoice_line_item.dart';
import 'package:admin/domain/expenses/expense_markup.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_lines_choice.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/expense_markup_removal.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/unbilled_line_items.dart';
import 'package:admin/utils/bidi.dart';
import 'package:admin/utils/formatting.dart';

/// The words the expense lines' headings need for a run with no category,
/// vendor or date, or one the device can't name. Read before the first
/// `await`.
class ExpenseLineLabels {
  const ExpenseLineLabels({
    this.noCategory = 'No category',
    this.noVendor = 'No vendor',
    this.unnamedCategory = 'Unnamed category',
    this.unnamedVendor = 'Unnamed vendor',
    this.noDate = 'No date',
  });

  factory ExpenseLineLabels.of(BuildContext context) => ExpenseLineLabels(
    noCategory: context.tr('uncategorized'),
    noVendor: context.tr('expense_lines_no_vendor'),
    unnamedCategory: context.tr('expense_lines_unnamed_category'),
    unnamedVendor: context.tr('expense_lines_unnamed_vendor'),
    noDate: context.tr('expense_lines_no_date'),
  );

  final String noCategory;
  final String noVendor;
  final String unnamedCategory;
  final String unnamedVendor;
  final String noDate;
}

/// What billing a client's expenses needs from the device: the formatter, the
/// client's currency through the same cascade the Add items sheet uses
/// (client, then its group, then the company), the default markup, the
/// remembered expense lines and the category and vendor names, for the
/// headings and for the line of an expense with no public notes.
class ExpenseBillingContext {
  const ExpenseBillingContext({
    required this.formatter,
    required this.grouping,
    required this.defaultMarkup,
    this.offersMinimum = false,
    this.clientCurrencyId,
    this.groupCurrencyId,
    this.categoryNames = const {},
    this.vendorNames = const {},
  });

  static Future<ExpenseBillingContext> load(
    Services services,
    String companyId,
    String clientId,
  ) async {
    final formatter = await services.formatterFor(companyId);
    Client? client;
    GroupSetting? group;
    if (clientId.isNotEmpty) {
      try {
        client = await services.clients
            .watchByRealId(companyId: companyId, id: clientId)
            .first;
        final groupId = client?.groupSettingsId ?? '';
        if (groupId.isNotEmpty) {
          group = await services.groupSettings
              .watchByRealId(companyId: companyId, id: groupId)
              .first;
        }
      } catch (_) {}
    }
    final grouping = ExpenseLinesPref.read(services);
    final names = await loadExpenseLineNames(services, companyId);
    final defaults = await readExpenseMarkupDefaults(
      services,
      companyId,
      formatter: formatter,
      invoiceCurrencyId: formatter.currencyIdFor(
        clientCurrencyId: client?.currencyId,
        groupCurrencyId: group?.currencyId,
      ),
    );
    return ExpenseBillingContext(
      formatter: formatter,
      grouping: grouping,
      defaultMarkup: defaults.markup,
      offersMinimum: defaults.offersMinimum,
      clientCurrencyId: client?.currencyId,
      groupCurrencyId: group?.currencyId,
      categoryNames: names.categories,
      vendorNames: names.vendors,
    );
  }

  final Formatter formatter;
  final ExpenseLineGrouping grouping;

  /// The default markup (Expense Settings), its minimum in the invoice's
  /// currency; [ExpenseMarkup.none] without one.
  final ExpenseMarkup defaultMarkup;

  /// Whether the company has the minimum markup setting; without it no
  /// surface shows a minimum.
  final bool offersMinimum;
  final String? clientCurrencyId;
  final String? groupCurrencyId;
  final Map<String, String> categoryNames;
  final Map<String, String> vendorNames;

  /// The invoice's currency.
  String get currencyId => formatter.currencyIdFor(
    clientCurrencyId: clientCurrencyId,
    groupCurrencyId: groupCurrencyId,
  );

  /// The invoice currency's decimal places, which a markup is rounded to.
  int get precision => formatter.precisionFor(
    clientCurrencyId: clientCurrencyId,
    groupCurrencyId: groupCurrencyId,
  );

  /// [expenses] as lines at [markup]: one per expense, laid out by
  /// [grouping]. One line per expense, ungrouped, is exactly
  /// `expenseInvoiceLineItem`, but for its notes: what the user typed
  /// ([descriptions], by expense id), or a suggestion where the public notes
  /// are blank.
  List<LineItem> lines(
    List<Expense> expenses, {
    required bool inclusive,
    required ExpenseMarkup markup,
    required ExpenseLineLabels labels,
    Map<String, String> descriptions = const {},
  }) => grouping == ExpenseLineGrouping.perExpense
      ? [
          for (final e in expenses)
            expenseInvoiceLineItem(
              e,
              invoiceInclusive: inclusive,
              markup: markup,
              precision: precision,
            ).copyWith(notes: _notes(e, descriptions[e.id])),
        ]
      : expensesToLineItems(
          expenses,
          invoiceInclusive: inclusive,
          markup: markup,
          precision: precision,
          grouping: grouping,
          categoryNames: categoryNames,
          vendorNames: vendorNames,
          formatter: formatter,
          noCategoryLabel: labels.noCategory,
          noVendorLabel: labels.noVendor,
          unnamedCategoryLabel: labels.unnamedCategory,
          unnamedVendorLabel: labels.unnamedVendor,
          noDateLabel: labels.noDate,
          descriptions: descriptions,
        );

  String _notes(Expense e, String? typed) {
    if (typed != null) return typed.trim();
    if (e.publicNotes.trim().isNotEmpty) return e.publicNotes;
    return suggestedExpenseLine(
      e,
      categoryNames: categoryNames,
      vendorNames: vendorNames,
      formatter: formatter,
    );
  }

  /// What the expense lines among [items] come to, in the client's currency.
  String money(List<LineItem> items) => formatter.money(
    items
        .where((li) => (li.expenseId ?? '').isNotEmpty)
        .fold<Decimal>(Decimal.zero, (sum, li) => sum + li.gross),
    clientCurrencyId: clientCurrencyId,
    groupCurrencyId: groupCurrencyId,
  );
}

/// Whether [expenses] are billed in more than one currency: each in its
/// conversion's currency when it has one, else its own. Their amounts can't
/// be added up then.
bool expensesInMixedCurrencies(Iterable<Expense> expenses) {
  String billedIn(Expense e) =>
      e.invoiceCurrencyId.isNotEmpty && e.foreignAmount > Decimal.zero
      ? e.invoiceCurrencyId
      : e.currencyId;
  return expenses.map(billedIn).where((c) => c.isNotEmpty).toSet().length > 1;
}

/// The toast a one-tap bill shows when it applied the default markup:
/// "Added with your 10% markup: $412.00 → $453.20", with Remove; no percent
/// where a minimum may have been what was added. Captured
/// from a context before the navigation, which may unmount it.
class ExpenseMarkupNotice {
  ExpenseMarkupNotice._(
    this._toasts,
    this._removeLabel,
    this._gone,
    this._nothingLeft,
    this._message,
    this._messageMixed,
    this._messageMinimum,
    this._messageMinimumMixed,
    this._rtl,
  );

  factory ExpenseMarkupNotice.of(BuildContext context) => ExpenseMarkupNotice._(
    Notify.capture(context),
    context.tr('remove'),
    context.tr('expense_markup_remove_gone'),
    context.tr('expense_markup_remove_none'),
    (percent, before, after) => context.tr('expense_markup_added', {
      'percent': percent,
      'before': before,
      'after': after,
    }),
    (percent) => context.tr('expense_markup_added_mixed', {'percent': percent}),
    (before, after) => context.tr('expense_markup_added_minimum', {
      'before': before,
      'after': after,
    }),
    context.tr('expense_markup_added_minimum_mixed'),
    Directionality.of(context) == TextDirection.rtl,
  );

  final ToastController? _toasts;
  final String _removeLabel;
  final String _gone;
  final String _nothingLeft;
  final String Function(String percent, String before, String after) _message;
  final String Function(String percent) _messageMixed;

  /// With a minimum set: some expenses may have got it and not the percent.
  final String Function(String before, String after) _messageMinimum;
  final String _messageMinimumMixed;

  /// Right to left: the amounts are isolated and the arrow turned, so the
  /// before still leads to the after.
  final bool _rtl;

  /// A removal for [marked] (the lines at [markup]) over [plain] (the same
  /// lines without it), tied to [draft]; null when there is no markup or it
  /// put no price up, so there is nothing to say.
  static ExpenseMarkupRemoval? attach({
    required Object draft,
    required ExpenseMarkup markup,
    required List<LineItem> marked,
    required List<LineItem> plain,
  }) {
    if (markup.isNone) return null;
    final removal = ExpenseMarkupRemoval(marked: marked, plain: plain);
    return removal.isEmpty ? null : (removal..attachTo(draft));
  }

  /// Shows the toast. Remove (or ⌘Z / Ctrl+Z) that can't take the markup off
  /// says why instead of doing nothing.
  ///
  /// [notes] are what the bill would otherwise have toasted on its own (a
  /// currency warning, a count of what was added); a phone draws only the
  /// newest toast, so they ride in this one's body. With [mixedCurrencies]
  /// the amounts are left out: two currencies don't add up to one.
  void show({
    required ExpenseMarkupRemoval removal,
    required ExpenseMarkup markup,
    required ExpenseBillingContext billing,
    required List<LineItem> marked,
    required List<LineItem> plain,
    List<String> notes = const [],
    bool mixedCurrencies = false,
  }) {
    final toasts = _toasts;
    if (toasts == null) return;
    String value(String s) => _rtl ? ltrIsolate(s) : s;
    final hasMinimum = markup.minimum > Decimal.zero;
    final percent = value(
      expenseMarkupPercentText(markup.percent, billing.formatter),
    );
    final before = billing.money(plain);
    final after = billing.money(marked);
    // Two currencies don't add up to one amount, and with no currency to
    // show them in there is none to show.
    final message = mixedCurrencies || before.isEmpty || after.isEmpty
        ? (hasMinimum ? _messageMinimumMixed : _messageMixed(percent))
        : pointArrows(
            hasMinimum
                ? _messageMinimum(value(before), value(after))
                : _message(percent, value(before), value(after)),
            rtl: _rtl,
          );
    toasts.success(
      message,
      // A line each (a detail keeps up to `kToastDetailMaxLines`): no glue
      // between sentences that a language may not want.
      detail: notes.isEmpty ? null : notes.join('\n'),
      action: NotifyAction(_removeLabel, () {
        switch (removal.remove()) {
          case ExpenseMarkupRemovalResult.removed:
          case ExpenseMarkupRemovalResult.alreadyRemoved:
            break;
          case ExpenseMarkupRemovalResult.editorGone:
            toasts.info(_gone);
          case ExpenseMarkupRemovalResult.nothingLeft:
            toasts.info(_nothingLeft);
        }
      }, undo: true),
    );
  }
}
