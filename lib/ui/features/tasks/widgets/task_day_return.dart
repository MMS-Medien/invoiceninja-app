import 'dart:async';

import 'package:go_router/go_router.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/tasks/tasks_view_mode.dart';
import 'package:admin/ui/core/list/list_entry_signal.dart';

/// The day a time view (Daily, Weekly, Calendar) was on when a task was opened
/// from it, so Back returns to that day. Opening a task disposes the view, and
/// each view starts on today: a user working through last Friday was thrown
/// back to today after every task.
///
/// For the way back only, in memory: taken once, by the same view and company,
/// and dropped when the date changes meanwhile, or when Tasks is opened from
/// the side menu. Leaving for anywhere else keeps nothing, so the side menu
/// opens on today as ever.
abstract final class TaskDayReturn {
  static ({TasksViewMode view, String companyId, Date day, Date on})? _left;
  static StreamSubscription<EntityType>? _menu;

  /// Called as [view] is disposed on [day]; null for its own default.
  static void leave(
    GoRouter? router, {
    required TasksViewMode view,
    required String companyId,
    required Date? day,
  }) {
    _menu ??= ListEntrySignal.entries.listen((type) {
      if (type == EntityType.task) _left = null;
    });
    final path = router?.routerDelegate.currentConfiguration.uri.path ?? '';
    _left = day != null && path.startsWith('/tasks/')
        ? (view: view, companyId: companyId, day: day, on: Date.today())
        : null;
  }

  /// The day to open [view] on, or null for its own default.
  static Date? take({required TasksViewMode view, required String companyId}) {
    final left = _left;
    if (left == null || left.view != view) return null;
    _left = null;
    return left.companyId == companyId && left.on == Date.today()
        ? left.day
        : null;
  }
}
