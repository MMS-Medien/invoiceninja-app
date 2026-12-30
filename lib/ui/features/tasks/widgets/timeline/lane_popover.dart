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
        // Outlined: in a dark theme a shadow alone doesn't part it from the page.
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(InRadii.r3),
          side: BorderSide(color: ctx.inTheme.borderStrong),
        ),
        child: body,
      ),
    ),
  );
}

/// Beside the block, in the room the lane leaves on its right, or on its left.
/// With room on neither side it sits at the window's far edge, under the block
/// (above it at the foot of the window), so what is edited stays readable.
/// Whole on the screen, whatever its height.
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
  static const double _gap = 8;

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
    final least = insets.top + _margin;
    final most = math.max(
      least,
      size.height - insets.bottom - childSize.height - _margin,
    );
    // rtl: physical — a global rectangle, whichever side has the room.
    final after = anchor.right + _margin;
    final before = anchor.left - childSize.width - _margin;
    final edge = math.max(_margin, size.width - childSize.width - _margin);
    if (after <= edge) return Offset(after, anchor.top.clamp(least, most));
    if (before >= _margin) return Offset(before, anchor.top.clamp(least, most));
    final under = anchor.bottom + _gap;
    final above = anchor.top - childSize.height - _gap;
    return Offset(
      edge,
      under <= most || above < least ? under.clamp(least, most) : above,
    );
  }

  @override
  bool shouldRelayout(_BesideBlock old) =>
      old.anchor != anchor || old.width != width || old.insets != insets;
}
