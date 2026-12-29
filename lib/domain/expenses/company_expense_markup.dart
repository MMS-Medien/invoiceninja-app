import 'package:decimal/decimal.dart';

import 'package:admin/domain/expense_invoice_line_item.dart';
import 'package:admin/domain/expenses/expense_markup_default.dart';

/// The company's default expense markup, shared by all its users: a percent
/// and the least it adds to each expense, an amount in the company's currency.
///
/// The one place that knows the two server names. Each is used only once the
/// server has sent it for the company ([isSeen]): a server without it stores
/// a key it doesn't know, so writing one there would make it look supported.
/// That is why they are read from and written to `Company.rawSettings`, which
/// holds what the server sent and nothing else, and are not fields of
/// `CompanySettingsApi` (docs/invoice-task-lines.md).
enum CompanyExpenseMarkup {
  percent('default_expense_markup'),
  minimum('minimum_expense_markup');

  const CompanyExpenseMarkup(this.key);

  /// Its key in `company.settings`.
  final String key;

  /// Whether the server has this setting: the key is there, whatever it holds.
  bool isSeen(Map<String, dynamic>? companySettings) =>
      companySettings?.containsKey(key) ?? false;

  /// The company's value; zero for none, for a server without the setting and
  /// for anything unusable (null, blank, text, a negative, a percent
  /// [isValidExpenseMarkupPercent] refuses). Takes a number or a string.
  Decimal read(Map<String, dynamic>? companySettings) {
    final value = Decimal.tryParse('${companySettings?[key] ?? ''}'.trim());
    if (value == null || value <= Decimal.zero) return Decimal.zero;
    return this == percent && !isValidExpenseMarkupPercent(value)
        ? Decimal.zero
        : value;
  }

  /// [companySettings] with [value], in the type the server sent it in (a
  /// setting of the other type is refused); unchanged where the server has
  /// not sent the key.
  Map<String, dynamic> write(
    Map<String, dynamic> companySettings,
    Decimal value,
  ) {
    if (!isSeen(companySettings)) return companySettings;
    final Object encoded = companySettings[key] is String
        ? value.toString()
        : value.isInteger
        ? value.toBigInt().toInt()
        : value.toDouble();
    return {...companySettings, key: encoded};
  }
}

/// The percent a user bills expenses at: the company's once it has one, else
/// their own ([ExpenseMarkupDefault]), which every user had before the
/// company could. Zero for none.
Decimal defaultExpenseMarkupPercent({
  required Map<String, dynamic>? companySettings,
  required Map<String, dynamic>? userSettings,
}) {
  final company = CompanyExpenseMarkup.percent.read(companySettings);
  return company > Decimal.zero
      ? company
      : ExpenseMarkupDefault.fromSettings(userSettings) ?? Decimal.zero;
}
