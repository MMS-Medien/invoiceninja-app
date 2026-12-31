import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/sentry_gate.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';

void main() {
  group('sentryShouldSend', () {
    test('hosted always sends', () {
      expect(sentryShouldSend(isHosted: true, reportErrors: true), isTrue);
      expect(sentryShouldSend(isHosted: true, reportErrors: false), isTrue);
    });

    test("self-hosted sends only with the account's report_errors", () {
      expect(sentryShouldSend(isHosted: false, reportErrors: true), isTrue);
      expect(sentryShouldSend(isHosted: false, reportErrors: false), isFalse);
    });
  });

  test('sessionSendsErrors reads the session, and signed out sends '
      'nothing', () {
    AuthSession session({required bool isHosted, required bool reportErrors}) =>
        AuthSession(
          baseUrl: 'https://invoicing.co',
          isHosted: isHosted,
          accountId: 'a',
          companies: const [],
          currentCompanyId: 'c',
          reportErrors: reportErrors,
        );
    expect(sessionSendsErrors(null), isFalse);
    for (final isHosted in [true, false]) {
      for (final reportErrors in [true, false]) {
        expect(
          sessionSendsErrors(
            session(isHosted: isHosted, reportErrors: reportErrors),
          ),
          isHosted || reportErrors,
          reason: 'hosted $isHosted, report_errors $reportErrors',
        );
      }
    }
  });

  test('only a web build reports by itself', () {
    expect(webErrorReportsBuilt, isFalse);
  });
}
