import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/l10n/localization.dart';

/// The grip under a pane that sets its height: drag it, or double-click it to
/// go back to the usual height. [onChanged] follows the drag; [onDone] fires
/// once it ends, which is when to store the height.
class PaneResizeHandle extends StatefulWidget {
  const PaneResizeHandle({
    super.key,
    required this.height,
    required this.onChanged,
    required this.onDone,
    required this.onReset,
  });

  /// The pane's height now, which a drag starts from.
  final double height;
  final ValueChanged<double> onChanged;
  final VoidCallback onDone;
  final VoidCallback onReset;

  @override
  State<PaneResizeHandle> createState() => _PaneResizeHandleState();
}

/// What one screen-reader step adds or takes.
const double _kStep = 40;

class _PaneResizeHandleState extends State<PaneResizeHandle> {
  bool _hovered = false;

  /// Where the drag began, and the height then. The height follows the pointer
  /// from there, so a drag past a limit has to come back before it counts.
  ({double y, double height})? _drag;

  void _end() {
    if (_drag == null) return;
    setState(() => _drag = null);
    widget.onDone();
  }

  void _stepBy(double delta) {
    widget.onChanged(widget.height + delta);
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final active = _hovered || _drag != null;
    final label = context.tr('drag_to_resize');
    return Semantics(
      container: true,
      slider: true,
      label: context.tr('height'),
      value: '${widget.height.round()}',
      increasedValue: '${(widget.height + _kStep).round()}',
      decreasedValue: '${(widget.height - _kStep).round()}',
      onIncrease: () => _stepBy(_kStep),
      onDecrease: () => _stepBy(-_kStep),
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeUpDown,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            // From the press, so the pane does not lag by the drag's slop.
            dragStartBehavior: DragStartBehavior.down,
            onVerticalDragStart: (d) => setState(
              () => _drag = (y: d.globalPosition.dy, height: widget.height),
            ),
            onVerticalDragUpdate: (d) {
              final drag = _drag;
              if (drag == null) return;
              widget.onChanged(drag.height + d.globalPosition.dy - drag.y);
            },
            onVerticalDragEnd: (_) => _end(),
            onVerticalDragCancel: _end,
            onDoubleTap: widget.onReset,
            child: SizedBox(
              height: Env.isTouchPrimary ? 44 : 16,
              child: Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: active ? tokens.accent : tokens.borderStrong,
                    borderRadius: BorderRadius.circular(InRadii.r1),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
