import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';

/// The paperclip on a list row whose record has documents attached, as the old
/// app showed. Nothing without any, [padding] included.
///
/// Not a control: a row already has exactly one destination. The hover text is
/// manual-triggered so it can't take the row's long press.
class DocumentsMark extends StatelessWidget {
  const DocumentsMark({
    super.key,
    required this.count,
    this.padding = EdgeInsets.zero,
  });

  /// [child] with the mark after it, for a name or number: a long one gives
  /// way to the mark.
  static Widget after({required int count, required Widget child}) => count <= 0
      ? child
      : Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: child),
            DocumentsMark(
              count: count,
              padding: const EdgeInsetsDirectional.only(start: 6),
            ),
          ],
        );

  /// [child] with the mark ahead of it, for a phone row's status pill, which
  /// keeps its end edge.
  static Widget before({required int count, required Widget child}) =>
      count <= 0
      ? child
      : Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DocumentsMark(
              count: count,
              padding: const EdgeInsetsDirectional.only(end: 6),
            ),
            child,
          ],
        );

  final int count;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    final label = '${context.tr('documents')}: $count';
    return Padding(
      padding: padding,
      child: Semantics(
        label: label,
        child: ExcludeSemantics(
          child: Tooltip(
            message: label,
            triggerMode: TooltipTriggerMode.manual,
            waitDuration: InTooltip.hintDelay,
            child: Icon(
              Icons.attach_file,
              size: 15,
              color: context.inTheme.ink3,
            ),
          ),
        ),
      ),
    );
  }
}
