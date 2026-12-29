import 'package:decimal/decimal.dart';

/// [seconds] as the hours an invoice line bills: three decimals, so what the
/// money brief says is ready to invoice is what the invoice then holds.
Decimal billableHoursOf(int seconds) =>
    Decimal.parse((seconds / 3600).toStringAsFixed(3));
