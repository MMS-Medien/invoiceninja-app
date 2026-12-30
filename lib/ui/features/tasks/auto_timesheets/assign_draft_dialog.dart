import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/domain/tasks/quick_log.dart';
import 'package:admin/domain/tasks/task_day.dart' show taskPrimaryLabel;
import 'package:admin/domain/tasks/timesheet_learning.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/client_picker_field.dart';
import 'package:admin/ui/core/widgets/entity_picker_field.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/projects/widgets/project_picker_field.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/timesheet_drafts_model.dart';
import 'package:admin/ui/features/tasks/widgets/quick_log_time_sheet.dart'
    show quickLogTaskLabel;
import 'package:admin/utils/number_label.dart';

/// Where a draft's time goes when no candidate is right: one of the tasks, or
/// a new one, named, with a client and a project if it has them. It only says
/// where; Approve is what logs it, except where [logs] names the time that
/// answering logs at once (time away). [about] names it otherwise: which time,
/// and what it was. [placeOf] tells apart two tasks of one name.
Future<TimesheetDestination?> showAssignDraftDialog(
  BuildContext context, {
  required Services services,
  required DraftRow row,
  String? logs,
  String? about,
  DraftPlace Function(String taskId)? placeOf,
}) => showDialog<TimesheetDestination>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (_) => _AssignDraftDialog(
    services: services,
    row: row,
    logs: logs,
    about: about,
    placeOf: placeOf,
  ),
);

class _AssignDraftDialog extends StatefulWidget {
  const _AssignDraftDialog({
    required this.services,
    required this.row,
    this.logs,
    this.about,
    this.placeOf,
  });

  final Services services;
  final DraftRow row;
  final String? logs;
  final String? about;
  final DraftPlace Function(String taskId)? placeOf;

  @override
  State<_AssignDraftDialog> createState() => _AssignDraftDialogState();
}

class _AssignDraftDialogState extends State<_AssignDraftDialog> {
  late final TextEditingController _name = TextEditingController(
    text: switch (widget.row.destination) {
      NewTaskDestination(:final name) when name.isNotEmpty => name,
      _ => widget.row.draft.suggestedName,
    },
  );
  late String _taskId = switch (widget.row.destination) {
    ExistingTaskDestination(:final taskId) => taskId,
    _ => '',
  };
  late bool _isNew = _taskId.isEmpty && _canCreate;
  late String _clientId = switch (widget.row.destination) {
    NewTaskDestination(:final clientId) => clientId,
    _ => '',
  };
  late String _projectId = switch (widget.row.destination) {
    NewTaskDestination(:final projectId) => projectId,
    _ => '',
  };

  String get _companyId => widget.row.companyId;

  bool get _canCreate =>
      widget.services.auth.session.value?.currentCompany?.can('create_task') ??
      false;

  bool get _canSave =>
      _isNew ? _name.text.trim().isNotEmpty : _taskId.isNotEmpty;

  bool _canEdit(Task t) =>
      widget.services.auth.session.value?.canEditRecord(
        'task',
        createdBy: t.userId,
        assignedTo: t.assignedUserId,
        recordId: t.id,
      ) ??
      false;

  Stream<List<Task>> _tasks() => widget.services.tasks
      .watchAllActive(companyId: _companyId)
      .map(
        (tasks) =>
            quickLogCandidates(tasks.where(_canEdit), day: widget.row.day),
      );

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// "Homepage copy · Harbor Coffee · Website refresh · #0045".
  String _label(Task t) {
    final place = widget.placeOf?.call(t.id);
    if (place == null) return quickLogTaskLabel(t);
    final name = taskPrimaryLabel(t, max: 80);
    final number = t.number.isEmpty ? '' : numberLabel(t.number);
    return [
      name,
      place.client,
      place.project,
      if (number != name) number,
    ].where((s) => s.isNotEmpty).join(' · ');
  }

  void _save() {
    if (!_canSave) return;
    Navigator.of(context).pop<TimesheetDestination>(
      _isNew
          ? NewTaskDestination(
              clientId: _clientId,
              projectId: _projectId,
              name: _name.text.trim(),
            )
          : ExistingTaskDestination(_taskId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final gap = SizedBox(height: InSpacing.md(context));
    return FormSaveScope(
      onSubmit: _save,
      enabled: _canSave,
      child: AlertDialog(
        title: Semantics(
          header: true,
          headingLevel: 1,
          child: Text(context.tr('drafts_assign_title')),
        ),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.logs ?? widget.about case final time?) ...[
                  LtrText(
                    time,
                    key: const Key('drafts_assign_time'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: context.inTheme.ink2,
                    ),
                  ),
                  gap,
                ],
                if (_canCreate) ...[
                  SegmentedButton<bool>(
                    key: const Key('drafts_assign_kind'),
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: false,
                        label: Text(context.tr('drafts_existing_task')),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text(context.tr('new_task')),
                      ),
                    ],
                    selected: {_isNew},
                    onSelectionChanged: (v) =>
                        setState(() => _isNew = v.single),
                  ),
                  gap,
                ],
                if (!_isNew)
                  EntityPickerField<Task>(
                    label: context.tr('task'),
                    cacheKey: (_companyId, widget.row.day),
                    selectedId: _taskId,
                    itemsStream: _tasks,
                    watchById: (id) => widget.services.tasks.watch(
                      companyId: _companyId,
                      id: id,
                    ),
                    displayString: _label,
                    idOf: (t) => t.id,
                    hintText: context.tr('task'),
                    emptyHintKey: 'no_records_found',
                    onChanged: (t) => setState(() => _taskId = t?.id ?? ''),
                  ),
                if (_isNew) ...[
                  LabeledField(
                    label: context.tr('description'),
                    child: TextField(
                      key: const Key('drafts_assign_name'),
                      controller: _name,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _save(),
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        labelText: context.tr('description'),
                        hintText: context.tr('timeline_new_task_name'),
                      ),
                    ),
                  ),
                  gap,
                  ClientPickerField(
                    companyId: _companyId,
                    selectedClientId: _clientId,
                    onSelected: (c) => setState(() {
                      if (c?.id != _clientId) _projectId = '';
                      _clientId = c?.id ?? '';
                    }),
                  ),
                  if (_clientId.isEmpty) ...[
                    const SizedBox(height: InSpacing.xs),
                    Text(
                      context.tr('drafts_no_client_hint'),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: context.inTheme.ink3,
                      ),
                    ),
                  ],
                  gap,
                  ProjectPickerField(
                    companyId: _companyId,
                    clientId: _clientId,
                    selectedId: _projectId,
                    onChanged: (p) => setState(() {
                      _projectId = p?.id ?? '';
                      if (p != null && p.clientId.isNotEmpty) {
                        _clientId = p.clientId;
                      }
                    }),
                  ),
                ],
                // The button closes a filled-in form: without this it reads as
                // the end, and the task as made.
                if (widget.logs == null) ...[
                  SizedBox(height: InSpacing.lg(context)),
                  Row(
                    key: const Key('drafts_assign_not_saved'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.info_outline,
                        size: 18,
                        color: context.inTheme.ink3,
                      ),
                      const SizedBox(width: InSpacing.sm),
                      Expanded(
                        child: Text(
                          context.tr(
                            _isNew
                                ? 'drafts_not_saved_new'
                                : 'drafts_not_saved_existing',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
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
          PrimaryDialogAction(
            label: context.tr(
              widget.logs != null
                  ? 'add'
                  : _isNew
                  ? 'drafts_use_new_task'
                  : 'drafts_use_task',
            ),
            autofocus: false,
            showEnterHint: false,
            onPressed: _canSave ? _save : null,
          ),
        ],
      ),
    );
  }
}
