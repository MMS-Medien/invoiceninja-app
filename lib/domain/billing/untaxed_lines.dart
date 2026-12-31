import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/billing/line_item_type.dart';

/// Which lines of a document the company's default line tax is offered for, and
/// putting it on them (docs/default-line-tax-offer.md).

/// One tax slot's value, as `defaultTaxTiers` gives it.
typedef LineTax = ({String name, Decimal rate});

/// The tax categories (`Product::PRODUCT_TYPE_*`) a standard tax belongs on:
/// physical goods, services, digital products and shipping, blank being one of
/// the first two (`taxCategoryAsSaved`). The rest say how the line is taxed
/// already: exempt, zero-rated, reverse charge, intra-community and override
/// have no tax on purpose, and a reduced-tax line's rate is not the default.
const _standardTaxCategories = {'', '1', '2', '3', '4'};

/// Whether [line] is filled in, has no tax, and is not untaxed for a reason
/// its own fields give.
///
/// Filled in is a price or a description, not a product name: the desktop
/// table's Item cell commits what is typed while looking for a product, and
/// picking one brings its own tax. A line with neither price nor quantity is a
/// heading, and prints no money. Expense and fee lines carry the tax they were
/// made with, or none.
bool lineLacksTax(LineItem line) =>
    (line.cost != Decimal.zero || line.notes.trim().isNotEmpty) &&
    !line.isTextOnly &&
    (line.typeId == LineItemType.standard ||
        line.typeId == LineItemType.task) &&
    (line.expenseId ?? '').isEmpty &&
    // A rate with no name is still charged, and a named 0% is a chosen tax.
    line.taxName1.trim().isEmpty &&
    line.taxName2.trim().isEmpty &&
    line.taxName3.trim().isEmpty &&
    line.taxRate1 == Decimal.zero &&
    line.taxRate2 == Decimal.zero &&
    line.taxRate3 == Decimal.zero &&
    _standardTaxCategories.contains(line.taxCategoryId);

/// Where in [lines] the ones that lack a tax are.
///
/// [saved] is the document's stored lines, null for a new one: a line still as
/// it was saved is left out, so an old untaxed document says nothing until a
/// line is added to it or changed.
List<int> untaxedLineIndexes(List<LineItem> lines, {List<LineItem>? saved}) {
  final found = [
    for (var i = 0; i < lines.length; i++)
      if (lineLacksTax(lines[i])) i,
  ];
  if (found.isEmpty || saved == null || saved.isEmpty) return found;
  // Counted, not a set: a copy of a saved line is a line added.
  final unchanged = <LineItem, int>{};
  for (final line in saved) {
    if (lineLacksTax(line)) unchanged[line] = (unchanged[line] ?? 0) + 1;
  }
  final changed = <int>[];
  for (final i in found) {
    final left = unchanged[lines[i]] ?? 0;
    left > 0 ? unchanged[lines[i]] = left - 1 : changed.add(i);
  }
  return changed;
}

/// [lines] with [taxes], by slot 1 to 3, on the ones at [indexes].
List<LineItem> withLineTaxes(
  List<LineItem> lines,
  List<int> indexes,
  Map<int, LineTax> taxes,
) {
  final next = [...lines];
  for (final i in indexes) {
    var line = next[i];
    taxes.forEach((slot, tax) {
      line = switch (slot) {
        1 => line.copyWith(taxName1: tax.name, taxRate1: tax.rate),
        2 => line.copyWith(taxName2: tax.name, taxRate2: tax.rate),
        3 => line.copyWith(taxName3: tax.name, taxRate3: tax.rate),
        _ => line,
      };
    });
    next[i] = line;
  }
  return next;
}
