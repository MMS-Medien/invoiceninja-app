import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/expenses/company_expense_markup.dart';

/// The company's default markup as the server sends it: used only once its
/// key is there, read forgivingly, and never written where it isn't.
void main() {
  const percent = CompanyExpenseMarkup.percent;
  const minimum = CompanyExpenseMarkup.minimum;
  final d = Decimal.parse;

  test('the server names', () {
    // The names asked of the server; a change there is made in the enum.
    expect(percent.key, 'default_expense_markup');
    expect(minimum.key, 'minimum_expense_markup');
  });

  test('seen is the key being there, each on its own', () {
    for (final setting in CompanyExpenseMarkup.values) {
      expect(setting.isSeen(null), isFalse);
      expect(setting.isSeen(const {'currency_id': '1'}), isFalse);
      for (final value in [null, '', 0, 'junk', 5]) {
        expect(setting.isSeen({setting.key: value}), isTrue, reason: '$value');
      }
    }
    expect(percent.isSeen({minimum.key: 5}), isFalse);
    expect(minimum.isSeen({percent.key: 5}), isFalse);
  });

  test('reads a number or a string; anything unusable is none', () {
    for (final setting in CompanyExpenseMarkup.values) {
      Decimal read(Object? value) => setting.read({setting.key: value});
      expect(read(10), d('10'));
      expect(read(12.5), d('12.5'));
      expect(read('12.50'), d('12.5'));
      expect(read(' 7 '), d('7'));
      for (final unusable in [
        null, '', '0', 0, 0.0, -5, '-5', 'abc', true, const <Object>[], //
        const <String, Object>{}, double.nan, double.infinity,
      ]) {
        expect(read(unusable), Decimal.zero, reason: '$unusable');
      }
      expect(setting.read(null), Decimal.zero);
      expect(setting.read(const {}), Decimal.zero);
    }
    // A percent has a ceiling, an amount none.
    expect(percent.read({percent.key: 1001}), Decimal.zero);
    expect(minimum.read({minimum.key: 1001}), d('1001'));
  });

  test('writes in the type the server sent, and leaves the rest alone', () {
    for (final setting in CompanyExpenseMarkup.values) {
      Object? written(Object? was, String value) => setting.write({
        'name': 'Co',
        setting.key: was,
      }, d(value))[setting.key];
      expect(written(0, '10'), isA<int>().having((v) => v, 'value', 10));
      expect(written(0, '12.5'), 12.5);
      expect(written(null, '12.5'), 12.5);
      expect(written('0', '12.5'), '12.5');
      expect(written('10', '0'), '0');
      expect(written(10, '0'), 0);
      expect(
        setting.write({'name': 'Co', setting.key: 0}, d('5'))['name'],
        'Co',
      );
    }
  });

  test('never written where the server has not sent it', () {
    const older = {'name': 'Co'};
    expect(percent.write(older, d('10')), older);
    expect(minimum.write(older, d('5')), older);
    expect(minimum.write({percent.key: 1}, d('5')), {percent.key: 1});
  });

  test('the company\'s percent wins once it has one; until then the user\'s '
      'own', () {
    Decimal resolve(Map<String, dynamic>? company, String? own) =>
        defaultExpenseMarkupPercent(
          companySettings: company,
          userSettings: {
            'flutter_expense_billing': {'markup': ?own},
          },
        );
    expect(resolve({percent.key: 20}, '10'), d('20'));
    expect(resolve({percent.key: 20}, null), d('20'));
    expect(resolve({percent.key: 0}, '10'), d('10'));
    expect(resolve({percent.key: null}, '10'), d('10'));
    expect(resolve({percent.key: 'junk'}, '10'), d('10'));
    expect(resolve(const {}, '10'), d('10'));
    expect(resolve(null, '10'), d('10'));
    expect(resolve({percent.key: 0}, null), Decimal.zero);
  });
}
