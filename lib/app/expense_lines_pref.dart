import 'package:decimal/decimal.dart';

import 'package:admin/app/services.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/domain/expenses/company_expense_markup.dart';
import 'package:admin/domain/expenses/expense_markup.dart';
import 'package:admin/utils/formatting.dart';

/// `DevicePrefKeys.invoiceExpenseLines`: how expenses added to an invoice
/// become lines, remembered from the last choice on this device, as
/// `TaskLinesPref` remembers the task lines. Through its one owner,
/// `Services.invoiceExpenseLinesPref`.
abstract final class ExpenseLinesPref {
  static ExpenseLineGrouping read(Services services) =>
      ExpenseLineGrouping.fromId(services.invoiceExpenseLinesPref.value);

  static Future<void> write(Services services, ExpenseLineGrouping g) =>
      services.invoiceExpenseLinesPref.set(g.id);
}

/// Category id → name and vendor id → name, for the expense lines'
/// headings: archived ones included, and a blank name left blank (never an
/// id). Both are local reads; a failed one leaves its map empty, and a run
/// the map can't name goes under the unnamed heading
/// (`expensesToLineItems`).
Future<({Map<String, String> categories, Map<String, String> vendors})>
loadExpenseLineNames(Services services, String companyId) async {
  var categories = const <String, String>{};
  var vendors = const <String, String>{};
  try {
    categories = await services.expenseCategories.namesOf(companyId: companyId);
  } catch (_) {}
  try {
    vendors = await services.vendors.headingNames(companyId: companyId);
  } catch (_) {}
  return (categories: categories, vendors: vendors);
}

/// The default markup expenses are billed at, and whether the company has the
/// minimum at all: without it (a server that hasn't sent the setting) no
/// surface offers one.
typedef ExpenseMarkupDefaults = ({ExpenseMarkup markup, bool offersMinimum});

/// The default expense markup in [companyId], [ExpenseMarkup.none] without
/// one: the company's percent, or the user's own while it has none
/// ([defaultExpenseMarkupPercent]), and the company's minimum, already in the
/// currency of the invoice, [invoiceCurrencyId]. Read from the device, so it
/// is the same offline. A read that fails counts as none, each on its own:
/// billing must never stop for it.
Future<ExpenseMarkupDefaults> readExpenseMarkupDefaults(
  Services services,
  String companyId, {
  required Formatter formatter,
  required String invoiceCurrencyId,
}) async {
  Map<String, dynamic>? companySettings;
  Map<String, dynamic>? userSettings;
  try {
    companySettings = (await services.company.get(companyId))?.rawSettings;
  } catch (_) {}
  try {
    userSettings = await services.userSettings.getSettings(companyId);
  } catch (_) {}
  final minimum = CompanyExpenseMarkup.minimum.read(companySettings);
  return (
    markup: ExpenseMarkup(
      percent: defaultExpenseMarkupPercent(
        companySettings: companySettings,
        userSettings: userSettings,
      ),
      minimum: minimum == Decimal.zero
          ? null
          : minimumMarkupIn(
              minimum,
              companyCurrencyId: formatter.settings.currencyId,
              invoiceCurrencyId: invoiceCurrencyId,
              currencies: formatter.currencies,
            ),
    ),
    offersMinimum: CompanyExpenseMarkup.minimum.isSeen(companySettings),
  );
}
