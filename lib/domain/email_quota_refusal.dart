import 'package:admin/domain/account_verification.dart';

/// The server's words for an email refused because the hosted account spent
/// its daily quota, in English: `SendEmailRequest` adds
/// `texts.email_quota_exceeded_subject` to a 422's `errors.error` (translated
/// into the company's language), and the billing documents' `bulk` email
/// action answers a 400 with it.
const kEmailQuotaRefusal = 'Account email quota exceeded.';

/// The translation key of that refusal.
const kEmailQuotaRefusalKey = 'email_quota_exceeded_subject';

/// Whether the server refused a change because the account's daily email quota
/// is spent. Read from its words, [message] and every [fieldErrors] line, in
/// English or as [translate] renders them; a refusal in a third language
/// isn't recognised and shows as the server wrote it. Presentation only: the
/// row stays failed until the user retries or discards it (docs/sync.md).
bool isEmailQuotaRefusal({
  required String message,
  Map<String, List<String>> fieldErrors = const {},
  String Function(String key)? translate,
}) => refusalSays(
  [message, for (final v in fieldErrors.values) ...v],
  english: kEmailQuotaRefusal,
  key: kEmailQuotaRefusalKey,
  translate: translate,
);
