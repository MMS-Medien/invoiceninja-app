import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/domain/tasks/task_day.dart';
import 'package:admin/domain/tasks/timeline_lane.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/tasks/widgets/edit/time_entry_editor_sheet.dart';
import 'package:admin/ui/features/tasks/widgets/time_log_problem_message.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/lane_popover.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_edits.dart';
import 'package:admin/ui/features/tasks/widgets/timeline/timeline_lane.dart';

/// The Edit entry form for a logged block of the timeline: the entry's own
/// editor beside it, or a bottom sheet on a narrow window, so a small fix
/// doesn't leave the day (docs/timeline-lane.md § A click edits the entry).
/// Every way out but Cancel saves, and a refused save keeps the form open.
/// Returns whether the task's time was changed.
Future<bool> showEditEntryForm(
  BuildContext context, {
  required String companyId,
  required LaneBlock block,
  required Rect anchor,
  required TimelineEdits edits,
}) async {
  final services = context.read<Services>();
  final task = block.task;
  final was = block.entry;
  final router = GoRouter.maybeOf(context);
  Company? company;
  try {
    company = await services.company
        .watchCompany(companyId)
        .first
        .timeout(const Duration(seconds: 1));
  } catch (_) {
    // The defaults below.
  }
  if (!context.mounted) return false;
  // The page under the form may drop its timeline while the form is open (a
  // tablet turned, a window made narrow), and the lane's context with it: the
  // form saves through the navigator's.
  final app = Navigator.of(context, rootNavigator: true).context;
  var changed = false;

  /// Null once saved, else why not.
  Future<String?> save(TimeEntry next) async {
    final fresh = await services.tasks
        .watch(companyId: companyId, id: task.id)
        .first
        .timeout(const Duration(seconds: 5), onTimeout: () => task);
    // Never null for a change that was not saved: null closes the form.
    if (!app.mounted) return '';
    if (fresh == null || fresh.isDeleted) {
      return app.tr('timeline_not_saved');
    }
    if (fresh.isInvoiced) return app.tr('timeline_invoiced');
    if (!laneLog(fresh).contains(was)) {
      return app.tr('timeline_changed_elsewhere');
    }
    final edit = editLaneEntry(fresh, was, next, now: DateTime.now());
    if (edit == null) return app.tr('please_enter_a_valid_duration');
    if (edit.problem case final problem?) {
      return timeLogProblemMessage(
        app,
        problem,
        formatter: services.formatterIfReady(companyId),
      );
    }
    changed = await edits.saveEntry(app, fresh, edit);
    if (changed) return null;
    return app.mounted ? app.tr('timeline_not_saved') : '';
  }

  final start = was.start?.toLocal();
  final stop = was.stop?.toLocal();
  await showBesideBlock(
    context,
    anchor: anchor,
    guarded: true,
    body: TimeEntryEditorSheet(
      initial: was,
      formatter: services.formatterIfReady(companyId),
      allowBillableToggle: company?.settings.allowBillableTaskItems ?? true,
      // A stop on another day is said whatever the setting: its time alone
      // would read as one before the start.
      showEndDate:
          (company?.showTaskEndDate ?? false) ||
          (start != null && stop != null && !DateUtils.isSameDay(start, stop)),
      showItemDescription: company?.settings.showTaskItemDescription ?? true,
      host: TimeEntryEditorHost(
        title: taskPrimaryLabel(task),
        subtitle: Builder(
          builder: (context) => LaneClientProject(
            task: task,
            style: TextStyle(fontSize: 13, color: context.inTheme.ink3),
          ),
        ),
        onSave: save,
        onRemove: () async {
          final edit = removeLaneEntry(task, block.index);
          if (edit == null || !app.mounted) return;
          changed = true;
          await edits.commit(app, block, edit, LaneChange.remove);
        },
        onOpenTask: () => router?.go('/tasks/${task.id}/edit'),
      ),
    ),
  );
  return changed;
}
