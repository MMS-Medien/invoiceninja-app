import 'package:material_ui/material_ui.dart';

/// The web's way to the check; a web view does it everywhere else.
VoidCallback renderTurnstile({
  required String siteKey,
  required bool dark,
  required bool compact,
  required void Function(String message) onMessage,
}) => () {};

Widget turnstileView() => const SizedBox.shrink();
