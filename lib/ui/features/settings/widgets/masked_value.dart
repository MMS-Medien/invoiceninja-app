import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/parsing.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/confirm_password_sheet.dart';
import 'package:admin/ui/core/widgets/notify.dart';

/// Typing in a field that shows the server's mask ([isMaskedValue]) replaces
/// the whole mask: `**********abc` would be saved as the value itself.
/// Deleting any of it clears the field.
class MaskedValueFormatter extends TextInputFormatter {
  const MaskedValueFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final before = oldValue.text;
    final after = newValue.text;
    if (!isMaskedValue(before) || after == before) return newValue;
    // What was typed or pasted: the new text less what is left of the mask on
    // either side of it.
    var start = 0;
    while (start < before.length &&
        start < after.length &&
        after[start] == '*') {
      start++;
    }
    var end = 0;
    while (end < before.length - start &&
        end < after.length - start &&
        after[after.length - 1 - end] == '*') {
      end++;
    }
    final typed = after.substring(start, after.length - end);
    return TextEditingValue(
      text: typed,
      selection: TextSelection.collapsed(offset: typed.length),
    );
  }
}

/// Whether the signed-in user can have the company's masked values shown: the
/// server's route is for admins and owners.
bool canRevealMaskedValues(BuildContext context) {
  final me = context.read<Services>().auth.session.value?.currentCompany;
  return (me?.isAdmin ?? false) || (me?.isOwner ?? false);
}

/// The stored value behind the mask of [apiKey] at [companyId], asking for the
/// password when the server needs it. Null when the user cancelled, when it
/// failed (said in a toast), or when the server has no such route.
Future<String?> revealMaskedValue(
  BuildContext context, {
  required String companyId,
  required String apiKey,
}) async {
  final services = context.read<Services>();
  var asked = false;
  var wrongPassword = false;
  while (true) {
    try {
      final values = await services.company.revealMaskedValues(companyId);
      final value = values[apiKey];
      return isMaskedValue(value) ? null : value;
    } on PasswordRequiredException catch (e) {
      wrongPassword = e.wrongPassword;
    } catch (e) {
      // No such route: a 404 is a `ServerException` here, see `ApiClient`.
      if (e is ServerException && e.statusCode == 404) return null;
      if (context.mounted) {
        Notify.error(context, context.tr('could_not_load_label'), error: e);
      }
      return null;
    }
    if (!context.mounted) return null;
    final ok = await showConfirmPasswordSheet(
      context,
      cache: services.passwordCache,
      afterRejection: asked,
      wrongPassword: wrongPassword,
    );
    if (!ok || !context.mounted) return null;
    asked = true;
  }
}
