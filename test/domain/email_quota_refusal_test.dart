import 'package:flutter_test/flutter_test.dart';

import 'package:admin/domain/email_quota_refusal.dart';

void main() {
  String german(String key) =>
      key == kEmailQuotaRefusalKey ? 'E-Mail-Kontingent überschritten.' : key;

  test('a 422 names it in its errors, a 400 in its message', () {
    expect(
      isEmailQuotaRefusal(
        message: 'The given data was invalid.',
        fieldErrors: const {
          'error': ['Account email quota exceeded.'],
        },
      ),
      isTrue,
    );
    expect(
      isEmailQuotaRefusal(message: 'Account email quota exceeded'),
      isTrue,
    );
  });

  test("in the app's language or English, whichever the server wrote", () {
    expect(
      isEmailQuotaRefusal(
        message: 'E-Mail-Kontingent überschritten.',
        translate: german,
      ),
      isTrue,
    );
    expect(
      isEmailQuotaRefusal(
        message: 'Account email quota exceeded.',
        translate: german,
      ),
      isTrue,
    );
  });

  test('nothing else is taken for it', () {
    expect(isEmailQuotaRefusal(message: ''), isFalse);
    expect(isEmailQuotaRefusal(message: 'This quote has expired.'), isFalse);
    expect(
      isEmailQuotaRefusal(
        message: kEmailQuotaRefusalKey,
        translate: (key) => key,
      ),
      isFalse,
      reason: 'a missing translation is the key, not the refusal',
    );
  });
}
