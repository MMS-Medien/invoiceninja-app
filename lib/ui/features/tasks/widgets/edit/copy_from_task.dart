import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/tasks/earlier_tasks.dart';
import 'package:admin/domain/tasks/task_day.dart' show taskPrimaryLabel;
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/tasks/view_models/task_edit_view_model.dart';

/// "Copy from a task" on a new task's Details card: pick an earlier task and
/// fill in what is still blank from it (`TaskEditViewModel.fillFrom`,
/// docs/tasks-views.md § A new task can be filled in from an earlier one).
/// Only a new task has it: the form leaves it out on edit.
class CopyFromTaskButton extends StatelessWidget {
  const CopyFromTaskButton({super.key, required this.vm});

  final TaskEditViewModel vm;

  Future<void> _pick(BuildContext context) async {
    final services = context.read<Services>();
    final companyId = vm.companyId;
    final task = await showDialog<Task>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (_) => CopyFromTaskDialog(companyId: companyId),
    );
    if (task == null) return;
    // A deleted client or project takes no new work. One the device does not
    // hold can't be told, and goes along as Clone sends it.
    final clients = await services.clients.getByIds(
      companyId: companyId,
      ids: [if (task.clientId.isNotEmpty) task.clientId],
    );
    final projects = await services.projects.getByIds(
      companyId: companyId,
      ids: [if (task.projectId.isNotEmpty) task.projectId],
    );
    if (vm.isDisposed) return;
    vm.fillFrom(
      task,
      withClient: !clients.any((c) => c.isDeleted),
      withProject: !projects.any((p) => p.isDeleted),
    );
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    // The card's header gives it all the width it asks for, so a long label
    // or large text wraps here instead of running past a phone's card.
    constraints: const BoxConstraints(maxWidth: 220),
    child: TextButton.icon(
      onPressed: vm.isSaving ? null : () => _pick(context),
      icon: const Icon(Icons.copy_all_outlined, size: 18),
      label: Text(context.tr('copy_from_task')),
    ),
  );
}

/// The earlier tasks in one searchable picker; picking one closes it.
///
/// Reads the device's store alone. Opening it asks the server for one page,
/// the newest tasks, so a device that has browsed few still offers some.
class CopyFromTaskDialog extends StatefulWidget {
  const CopyFromTaskDialog({super.key, required this.companyId});

  final String companyId;

  @override
  State<CopyFromTaskDialog> createState() => _CopyFromTaskDialogState();
}

class _CopyFromTaskDialogState extends State<CopyFromTaskDialog> {
  /// How far back it looks: the last 1,000 tasks to change.
  static const int _pages = 20;

  StreamSubscription<List<Task>>? _watch;
  List<Task>? _tasks;
  Map<String, String> _clients = const {};
  Map<String, String> _projects = const {};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final services = context.read<Services>();
    final companyId = widget.companyId;
    unawaited(
      services.tasks
          .ensurePageLoaded(companyId: companyId, page: 1, ignoreCursor: true)
          // Offline: what the device holds is the list.
          .catchError((Object _) => false),
    );
    // The names first, so no row changes its text once shown.
    final clients = await services.clients
        .watchAllNames(companyId: companyId)
        .first;
    final projects = await services.projects
        .watchAllNames(companyId: companyId)
        .first;
    if (!mounted) return;
    _clients = {for (final c in clients) c.id: c.name};
    _projects = {for (final p in projects) p.id: p.name};
    _watch = services.tasks
        .watchPage(companyId: companyId, loadedPages: _pages)
        .listen((tasks) => setState(() => _tasks = earlierTasks(tasks)));
  }

  @override
  void dispose() {
    _watch?.cancel();
    super.dispose();
  }

  /// "Acme Corp · Website": whose work it was.
  String _whose(Task t) =>
      [?_clients[t.clientId], ?_projects[t.projectId]].join(' · ');

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final tasks = _tasks;
    return AlertDialog(
      // At the top, so the list opens below the field, clear of the title and
      // of a phone's keyboard, rather than over them.
      alignment: Alignment.topCenter,
      title: Text(context.tr('copy_from_task')),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr('copy_from_task_help'),
                style: TextStyle(color: tokens.ink3, fontSize: 13),
              ),
              SizedBox(height: InSpacing.md(context)),
              SearchableDropdownField<Task>(
                label: context.tr('task'),
                items: tasks ?? const [],
                initialValue: null,
                displayString: (t) => taskPrimaryLabel(t, max: 80),
                idOf: (t) => t.id,
                searchTextOf: _whose,
                optionTrailingBuilder: (context, t) => ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(
                    _whose(t),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: tokens.ink3, fontSize: 12),
                  ),
                ),
                // Null while still loading, so it doesn't say there are none.
                emptyHintKey: tasks == null ? null : 'no_records_found',
                // The user just asked for the list.
                autofocus: true,
                onChanged: (t) {
                  if (t != null) Navigator.of(context).pop(t);
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('cancel')),
        ),
      ],
    );
  }
}
