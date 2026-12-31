// Which lines the default line tax is offered for (docs/default-line-tax-offer.md).

import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/domain/billing/line_item_type.dart';
import 'package:admin/domain/billing/untaxed_lines.dart';
import 'package:admin/domain/product_tax_categories.dart';

Decimal d(String v) => Decimal.parse(v);

LineItem line(String notes, {String cost = '10'}) =>
    emptyLineItem().copyWith(notes: notes, cost: d(cost));

void main() {
  group('lineLacksTax', () {
    test('a line counts once it has a price or a description', () {
      expect(lineLacksTax(emptyLineItem()), isFalse);
      expect(lineLacksTax(line('  \n', cost: '0')), isFalse);
      expect(lineLacksTax(line('Design work', cost: '0')), isTrue);
      expect(lineLacksTax(line('')), isTrue);
      expect(lineLacksTax(line('', cost: '-5')), isTrue);
      // Typed while looking for a product, which brings its own tax.
      expect(
        lineLacksTax(emptyLineItem().copyWith(productKey: 'wid')),
        isFalse,
      );
    });

    test('a heading, with no price or quantity, does not', () {
      expect(lineLacksTax(textLineItem().copyWith(notes: 'Phase 1')), isFalse);
    });

    test('a tax in any slot counts, a name or a rate alone included', () {
      final l = line('a');
      for (final taxed in [
        l.copyWith(taxName1: 'VAT', taxRate1: d('20')),
        l.copyWith(taxName2: 'PST', taxRate2: d('7')),
        l.copyWith(taxName3: 'City', taxRate3: d('1')),
        l.copyWith(taxName1: 'Zero rated'),
        l.copyWith(taxRate3: d('1')),
      ]) {
        expect(lineLacksTax(taxed), isFalse, reason: '$taxed');
      }
    });

    test('every tax category is decided on', () {
      final l = line('a');
      const taxed = {'1', '2', '3', '4'};
      for (final id in ['', ...kProductTaxCategories.keys]) {
        expect(
          lineLacksTax(l.copyWith(taxCategoryId: id)),
          id.isEmpty || taxed.contains(id),
          reason: 'category "$id"',
        );
      }
      expect(lineLacksTax(l.copyWith(taxCategoryId: '11')), isFalse);
    });

    test('product and hourly lines only', () {
      for (final type in LineItemType.values) {
        expect(
          lineLacksTax(line('a').copyWith(typeId: type)),
          type == LineItemType.standard || type == LineItemType.task,
          reason: type.name,
        );
      }
      expect(lineLacksTax(line('a').copyWith(expenseId: 'e1')), isFalse);
      expect(
        lineLacksTax(
          line('a').copyWith(typeId: LineItemType.task, taskId: 't1'),
        ),
        isTrue,
      );
    });
  });

  group('untaxedLineIndexes', () {
    final a = line('a');
    final b = line('b');
    final taxed = line('c').copyWith(taxName1: 'VAT', taxRate1: d('20'));

    test('every untaxed line of a new document', () {
      expect(untaxedLineIndexes([a, taxed, b, emptyLineItem()]), [0, 2]);
      expect(untaxedLineIndexes(const []), isEmpty);
    });

    test('only what was added to a saved one, or changed on it', () {
      final saved = [a, b, taxed];
      expect(untaxedLineIndexes(saved, saved: saved), isEmpty);
      // Moved, or one removed: nothing was added.
      expect(untaxedLineIndexes([b, taxed, a], saved: saved), isEmpty);
      expect(untaxedLineIndexes([b], saved: saved), isEmpty);
      expect(untaxedLineIndexes([...saved, line('new')], saved: saved), [3]);
      expect(
        untaxedLineIndexes([a, b.copyWith(cost: d('11')), taxed], saved: saved),
        [1],
      );
      // A copy of a saved line is a line added.
      expect(untaxedLineIndexes([a, a, b], saved: saved), [1]);
    });
  });

  test('withLineTaxes fills the slots given, on the lines given', () {
    final lines = [line('a'), line('b'), line('c')];
    final next = withLineTaxes(
      lines,
      [0, 2],
      {1: (name: 'GST', rate: d('5')), 3: (name: 'City', rate: d('1.5'))},
    );
    expect(next[1], same(lines[1]));
    for (final i in [0, 2]) {
      expect(
        next[i],
        lines[i].copyWith(
          taxName1: 'GST',
          taxRate1: d('5'),
          taxName3: 'City',
          taxRate3: d('1.5'),
        ),
      );
    }
  });
}
