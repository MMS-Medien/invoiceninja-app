import 'package:admin/app/logging.dart';
import 'package:admin/data/db/db_open_exception.dart';

/// [text] as an error report carries it: [redact]ed, a database error without
/// its statement ([dbErrorText]), and a parse error without the line it was
/// reading. What is left says what went wrong and not what it was about.
String errorReportText(String text) {
  final error = dbErrorText(text);
  return redact(
    error.contains('FormatException') ? error.split('\n').first : error,
  );
}
