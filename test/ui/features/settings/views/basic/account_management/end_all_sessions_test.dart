import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/ui/features/settings/views/basic/account_management/security_settings_screen.dart';

void main() {
  AuthSession at(String url) => AuthSession(
    baseUrl: url,
    isHosted: false,
    accountId: 'a',
    companies: const [],
    currentCompanyId: 'c',
  );

  test('End All Sessions is not offered on the public demo account', () {
    expect(offersEndAllSessions(at('https://example.test')), isTrue);
    expect(offersEndAllSessions(at('https://demo.invoiceninja.com')), isFalse);
    expect(
      offersEndAllSessions(at('https://example.test'), isDemoBuild: true),
      isFalse,
    );
  });
}
