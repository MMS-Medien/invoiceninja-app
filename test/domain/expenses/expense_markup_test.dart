import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/currency.dart';
import 'package:admin/domain/expenses/expense_markup.dart';

Decimal d(String s) => Decimal.parse(s);

/// The one place a markup is worked out: each expense gets the higher of the
/// percent and the minimum.
void main() {
  group('amountOn', () {
    ExpenseMarkup markup({String? percent, String? minimum}) => ExpenseMarkup(
      percent: percent == null ? null : d(percent),
      minimum: minimum == null ? null : d(minimum),
    );

    test('the higher of the two', () {
      final m = markup(percent: '10', minimum: '5');
      expect(m.amountOn(d('10')), d('5'));
      expect(m.amountOn(d('50')), d('5'));
      expect(m.amountOn(d('50.10')), d('5.01'));
      expect(m.amountOn(d('412')), d('41.2'));
    });

    test('no minimum is the percent alone, and no percent the minimum '
        'alone', () {
      expect(markup(percent: '10').amountOn(d('10')), d('1'));
      expect(markup(percent: '10', minimum: '0').amountOn(d('10')), d('1'));
      expect(markup(percent: '10', minimum: '-5').amountOn(d('10')), d('1'));
      expect(markup(minimum: '5').amountOn(d('412')), d('5'));
      expect(markup(percent: '0', minimum: '5').amountOn(d('412')), d('5'));
      expect(ExpenseMarkup.none.amountOn(d('10')), Decimal.zero);
    });

    test('a refund and a free item get no minimum', () {
      final m = markup(percent: '10', minimum: '5');
      expect(m.amountOn(Decimal.zero), Decimal.zero);
      expect(m.amountOn(d('-20')), d('-2'));
      expect(markup(minimum: '5').amountOn(d('-20')), Decimal.zero);
    });

    test('isNone', () {
      expect(ExpenseMarkup.none.isNone, isTrue);
      expect(markup(percent: '0', minimum: '0').isNone, isTrue);
      expect(markup(percent: '1').isNone, isFalse);
      expect(markup(minimum: '1').isNone, isFalse);
    });

    test('priceOf rounds only a price it changed', () {
      final m = markup(minimum: '5');
      expect(m.priceOf(d('1.23456'), precision: 2), d('6.23'));
      expect(m.priceOf(d('1.23456'), precision: 0), d('6'));
      expect(m.priceOf(d('-1.23456'), precision: 2), d('-1.23456'));
      expect(
        ExpenseMarkup.none.priceOf(d('1.23456'), precision: 2),
        d('1.23456'),
      );
    });
  });

  group('parseMinimumMarkup', () {
    test('blank is none; plain amounts are read', () {
      expect(parseMinimumMarkup(null), Decimal.zero);
      expect(parseMinimumMarkup(' '), Decimal.zero);
      expect(parseMinimumMarkup('0'), Decimal.zero);
      expect(parseMinimumMarkup('5'), d('5'));
      expect(parseMinimumMarkup('.5'), d('0.5'));
      expect(parseMinimumMarkup('2.50'), d('2.5'));
      expect(parseMinimumMarkup('1,250.00'), d('1250'));
    });

    test('the decimal comma', () {
      expect(
        parseMinimumMarkup('2,50', useCommaAsDecimalPlace: true),
        d('2.5'),
      );
      expect(
        parseMinimumMarkup('1.250,00', useCommaAsDecimalPlace: true),
        d('1250'),
      );
    });

    test('anything else is not valid, never "no minimum"', () {
      for (final bad in ['abc', '-5', r'$', '.', '1.2.3', '5*2', '10%']) {
        expect(parseMinimumMarkup(bad), isNull, reason: bad);
      }
      expect(parseMinimumMarkup('1,2,3', useCommaAsDecimalPlace: true), isNull);
    });
  });

  group('minimumMarkupIn', () {
    Currency currency(String id, String rate, int precision) =>
        Currency.fromMap({
          'id': id,
          'name': id,
          'code': id,
          'symbol': id,
          'precision': precision,
          'exchange_rate': rate,
        });
    final currencies = {
      'usd': currency('usd', '1', 2),
      'eur': currency('eur', '0.9', 2),
      'jpy': currency('jpy', '150', 0),
      'odd': currency('odd', '0', 2),
    };
    Decimal? inCurrency(String minimum, String to, {String from = 'usd'}) =>
        minimumMarkupIn(
          d(minimum),
          companyCurrencyId: from,
          invoiceCurrencyId: to,
          currencies: currencies,
        );

    test('converted and rounded to the invoice currency', () {
      expect(inCurrency('5', 'usd'), d('5'));
      expect(inCurrency('5', 'eur'), d('4.5'));
      expect(inCurrency('5', 'jpy'), d('750'));
      expect(inCurrency('750', 'usd', from: 'jpy'), d('5'));
    });

    test('with no rate there is no minimum, never the bare number', () {
      expect(inCurrency('5', 'gbp'), isNull);
      expect(inCurrency('5', 'odd'), isNull);
      expect(inCurrency('5', 'usd', from: 'odd'), isNull);
    });
  });
}
