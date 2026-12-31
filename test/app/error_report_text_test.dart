import 'dart:convert';

import 'package:admin/app/error_report_text.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/common.dart';

void main() {
  test('a database error keeps its reason and loses its statement', () {
    final error = SqliteException(
      extendedResultCode: 13,
      message: 'database or disk is full',
      operation: 'executing statement',
      causingStatement: 'INSERT INTO clients VALUES (?, ?)',
      parametersToStatement: ['Harbor Coffee', 'jo@example.com'],
    );
    final text = errorReportText('$error');
    expect(text, contains('database or disk is full'));
    expect(text, isNot(contains('Harbor')));
    expect(text, isNot(contains('example.com')));
  });

  test('a parse error keeps its reason and loses what it was reading', () {
    String? text;
    try {
      jsonDecode('{"name": Harbor Coffee}');
    } on FormatException catch (e) {
      text = errorReportText('$e');
    }
    expect(text, startsWith('FormatException: '));
    expect(text, isNot(contains('Harbor')));
  });

  test('any other text is only redacted', () {
    expect(errorReportText('Bad state: No element'), 'Bad state: No element');
  });
}
