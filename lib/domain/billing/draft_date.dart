import 'package:admin/data/models/value/date.dart';

/// The dates of a draft written some days ago, moved to the day it is sent.
typedef DraftDates = ({Date date, Date? dueDate, Date? partialDueDate});

/// The dates of a draft dated [date], moved to [today]; null when it is dated
/// today or later, or not at all. A due date keeps its distance from the date,
/// so Net 30 is still 30 days.
DraftDates? draftDatesFrom(
  Date today, {
  required Date? date,
  Date? dueDate,
  Date? partialDueDate,
}) {
  if (date == null) return null;
  final days = today.differenceInDays(date);
  if (days <= 0) return null;
  return (
    date: today,
    dueDate: dueDate?.addDays(days),
    partialDueDate: partialDueDate?.addDays(days),
  );
}

/// What is out of date about a draft about to be emailed: the [oldDate] it
/// carries, when that is before today, and the [passedDue] date, when that is.
typedef DraftDateProblem = ({Date? oldDate, Date? passedDue});

/// What to ask about before a draft with these dates is emailed; null when
/// there is nothing to. For a draft only: a sent invoice's dates are meant to
/// be old, and its reminders would ask every time (invoiceninja/app#282).
DraftDateProblem? draftDateProblem(
  Date today, {
  required Date? date,
  Date? dueDate,
  Date? partialDueDate,
}) {
  bool past(Date? d) => d != null && today.differenceInDays(d) > 0;
  final oldDate = past(date) ? date : null;
  // The deposit's comes first, so it is the one that has passed for longer.
  final passedDue = past(partialDueDate)
      ? partialDueDate
      : past(dueDate)
      ? dueDate
      : null;
  if (oldDate == null && passedDue == null) return null;
  return (oldDate: oldDate, passedDue: passedDue);
}
