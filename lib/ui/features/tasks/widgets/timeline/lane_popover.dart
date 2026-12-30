import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/ui/core/fold_geometry.dart';

/// Shows [body] beside a block of the timeline: a popover next to [anchor]
/// (global) on a wide window, a bottom sheet on a narrow one. Completes when
/// it closes.
///
/// [guarded] is for a body that saves on every way out but Cancel (a
/// [PopScope]): its sheet can't be swiped away, which goes past the scope.
Future<void> showBesideBlock(
  BuildContext context, {
  required Rect anchor,
  required Widget body,
  double width = 400,
  bool guarded = false,
}) {
  if (MediaQuery.sizeOf(context).width < 600) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: !guarded,
      showDragHandle: !guarded,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: body,
      ),
    );
  }
  return showGeneralDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    pageBuilder: (ctx, _, _) => CustomSingleChildLayout(
      delegate: _BesideBlock(
        anchor: anchor,
        width: width,
        insets: MediaQuery.viewInsetsOf(ctx) + MediaQuery.viewPaddingOf(ctx),
      ),
      child: Material(
        elevation: 8,
        color: ctx.inTheme.surface,
        borderRadius: BorderRadius.circular(InRadii.r3),
        child: body,
      ),
    ),
  );
}

/// Beside the block, in the room the lane leaves on its right; on its left
/// when there is none. Whole on the screen, whatever its height.
class _BesideBlock extends SingleChildLayoutDelegate {
  _BesideBlock({
    required this.anchor,
    required this.width,
    required this.insets,
  });

  final Rect anchor;
  final double width;

  /// What the system and the keyboard cover.
  final EdgeInsets insets;

  static const double _margin = 12;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth: math.min(width, constraints.maxWidth - 2 * _margin),
        maxWidth: math.min(width, constraints.maxWidth - 2 * _margin),
        maxHeight: math.max(
          0,
          constraints.maxHeight - insets.vertical - 2 * _margin,
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var left = anchor.right + _margin;
    if (left + childSize.width > size.width - _margin) {
      left = math.max(_margin, anchor.left - childSize.width - _margin);
    }
    final least = insets.top + _margin;
    final most = size.height - insets.bottom - childSize.height - _margin;
    return Offset(left, anchor.top.clamp(least, math.max(least, most)));
  }

  @override
  bool shouldRelayout(_BesideBlock old) =>
      old.anchor != anchor || old.width != width || old.insets != insets;
}
