import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/billing/draft_date.dart';

void main() {
  const today = Date(2026, 3, 30);

  test('an old draft moves to today, its due dates as far off as before', () {
    expect(
      draftDatesFrom(
        today,
        // Across a daylight-saving change.
        date: const Date(2026, 3, 1),
        dueDate: const Date(2026, 3, 31),
        partialDueDate: const Date(2026, 3, 8),
      ),
      (
        date: today,
        dueDate: const Date(2026, 4, 29),
        partialDueDate: const Date(2026, 4, 6),
      ),
    );
  });

  test('a due date it has not got stays unset', () {
    expect(draftDatesFrom(today, date: const Date(2026, 3, 29)), (
      date: today,
      dueDate: null,
      partialDueDate: null,
    ));
  });

  test('one dated today, later, or not at all is left alone', () {
    expect(draftDatesFrom(today, date: today), isNull);
    expect(draftDatesFrom(today, date: const Date(2026, 4, 1)), isNull);
    expect(draftDatesFrom(today, date: null), isNull);
  });

  group('draftDateProblem', () {
    const today = Date(2026, 3, 30);

    test('nothing to ask about dates still to come, or none', () {
      expect(draftDateProblem(today, date: today), isNull);
      expect(
        draftDateProblem(today, date: today, dueDate: today),
        isNull,
        reason: 'due today is not passed',
      );
      expect(draftDateProblem(today, date: null), isNull);
    });

    test('an old date, a passed due date, or both', () {
      const old = Date(2026, 3, 1);
      const due = Date(2026, 3, 29);
      expect(
        draftDateProblem(today, date: old, dueDate: const Date(2026, 4, 9)),
        (oldDate: old, passedDue: null),
      );
      expect(draftDateProblem(today, date: today, dueDate: due), (
        oldDate: null,
        passedDue: due,
      ));
      expect(draftDateProblem(today, date: old, dueDate: due), (
        oldDate: old,
        passedDue: due,
      ));
    });

    test("a deposit's due date counts too", () {
      const deposit = Date(2026, 3, 20);
      expect(
        draftDateProblem(
          today,
          date: today,
          dueDate: const Date(2026, 4, 20),
          partialDueDate: deposit,
        ),
        (oldDate: null, passedDue: deposit),
      );
    });
  });
}
