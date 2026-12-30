import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Scrolls a rich-text field's own scroll view, taming what super_editor does
/// to it while the mouse drags a selection.
///
/// super_editor scrolls on every frame of a drag whose pointer is within 100
/// px of the view's top or bottom, and has no setting for it. A notes field is
/// around 200 px tall, so those two bands cover it: any drag in a field that
/// was not already at its top flung the text up from under the pointer.
/// → `docs/rich-text-editing.md`
class EditorScrollController extends ScrollController {
  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _EditorScrollPosition(
    physics: physics,
    context: context,
    initialPixels: initialScrollOffset,
    keepScrollOffset: keepScrollOffset,
    oldPosition: oldPosition,
    debugLabel: debugLabel,
  );
}

/// How near an edge the pointer comes before a drag scrolls.
const double _kEdge = 20;

/// The most one frame scrolls, however far outside the view the pointer is.
const double _kMaxStep = 20;

/// super_editor's `AutoScrollController` defaults: how deep its bands are, and
/// how far it scrolls per frame with the pointer right on the edge.
const double _kPackageEdge = 100;
const double _kPackageStep = 20;

class _EditorScrollPosition extends ScrollPositionWithSingleContext {
  _EditorScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
  });

  @override
  void jumpTo(double value) {
    // The package's drag scroll jumps from a ticker. Nothing else here does:
    // the scrollbar jumps from a pointer event, and Flutter's own animations
    // don't come through `jumpTo`.
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.transientCallbacks) {
      super.jumpTo(value);
      return;
    }
    // The step is in proportion to how deep in the band the pointer is, so it
    // says where the pointer is.
    final step = value - pixels;
    final depth = step.abs() * _kPackageEdge / _kPackageStep;
    final past = depth - (_kPackageEdge - _kEdge);
    if (past <= 0) return;
    final next = math.min(past * _kPackageStep / _kPackageEdge, _kMaxStep);
    super.jumpTo(
      (pixels + (step < 0 ? -next : next)).clamp(
        minScrollExtent,
        maxScrollExtent,
      ),
    );
  }
}
