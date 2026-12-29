import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';

import 'package:admin/data/models/value/currency.dart';
import 'package:admin/utils/formatting.dart';

/// What is added to an expense's price when billing it: a [percent] of
/// it, and a [minimum] amount for the cheap ones, a few percent of a small
/// part being next to nothing. Each expense gets whichever is higher.
///
/// The one place a markup is worked out ([amountOn], [priceOf]). Everything
/// that bills an expense takes one of these, never a bare percent, so none
/// can leave the minimum out (docs/invoice-task-lines.md).
@immutable
class ExpenseMarkup {
  ExpenseMarkup({Decimal? percent, Decimal? minimum})
    : percent = percent ?? Decimal.zero,
      minimum = minimum ?? Decimal.zero;

  /// No markup: every price as it is.
  static final ExpenseMarkup none = ExpenseMarkup();

  /// Zero for none.
  final Decimal percent;

  /// The least added to each expense, in the invoice's currency; zero for
  /// none.
  final Decimal minimum;

  bool get isNone => percent <= Decimal.zero && minimum <= Decimal.zero;

  /// What is added to [price], one expense's price as the invoice takes it
  /// (converted, gross on an inclusive invoice and net on an exclusive one).
  ///
  /// The minimum is only for a price above zero: a refund is not billed for
  /// more than it gave back, and a free item stays free.
  Decimal amountOn(Decimal price) {
    final share = percent > Decimal.zero
        ? price *
              (percent / Decimal.fromInt(100)).toDecimal(
                scaleOnInfinitePrecision: 10,
              )
        : Decimal.zero;
    return price > Decimal.zero && minimum > share ? minimum : share;
  }

  /// [price] with the markup on it, rounded to [precision]; exactly [price],
  /// not rounded, when nothing is added.
  Decimal priceOf(Decimal price, {required int precision}) {
    final added = amountOn(price);
    return added == Decimal.zero
        ? price
        : (price + added).round(scale: precision);
  }

  @override
  bool operator ==(Object other) =>
      other is ExpenseMarkup &&
      other.percent == percent &&
      other.minimum == minimum;

  @override
  int get hashCode => Object.hash(percent, minimum);

  @override
  String toString() => 'ExpenseMarkup($percent%, minimum $minimum)';
}

/// Reads a typed minimum markup: blank is none (zero), and the company's
/// decimal comma is honoured ([parseDecimal]). Null for anything that is not
/// a plain amount of zero or more, which must not save as "no minimum".
Decimal? parseMinimumMarkup(
  String? input, {
  bool useCommaAsDecimalPlace = false,
}) {
  final text = (input ?? '').replaceAll(RegExp(r'\s'), '');
  if (text.isEmpty) return Decimal.zero;
  final point = useCommaAsDecimalPlace ? ',' : '.';
  if (!RegExp(r'^\+?[0-9.,]*$').hasMatch(text) ||
      !RegExp('[0-9]').hasMatch(text) ||
      point.allMatches(text).length > 1) {
    return null;
  }
  return parseDecimal(text, useCommaAsDecimalPlace: useCommaAsDecimalPlace);
}

/// The company's default [minimum], kept in the company's currency, in the
/// currency of the invoice ([invoiceCurrencyId]) and rounded to its decimal
/// places: $5.00 is ¥750 on a yen invoice, never ¥5.
///
/// Null when the app has no rate between the two: the bare number would be
/// another amount altogether, so there is no minimum then.
Decimal? minimumMarkupIn(
  Decimal minimum, {
  required String companyCurrencyId,
  required String invoiceCurrencyId,
  required Map<String, Currency> currencies,
}) {
  final precision = currencies[invoiceCurrencyId]?.precision ?? 2;
  if (companyCurrencyId == invoiceCurrencyId) {
    return minimum.round(scale: precision);
  }
  final rate = crossCurrencyRate(
    currencies,
    fromExpenseCurrencyId: companyCurrencyId,
    toInvoiceCurrencyId: invoiceCurrencyId,
  );
  if (rate == null || rate <= Decimal.zero) return null;
  return (minimum * rate).round(scale: precision);
}
