import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/auto_timesheets_controls.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/domain/tasks/recording_platform.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/in_scrollbar.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/tasks/auto_timesheets/meetings_source.dart';

/// Automatic timesheets' consent: what it records and never records, and then,
/// with recording on, what may be added to it
/// (docs/automatic-timesheets.md § Recording starts only after consent).
///
/// Consent is explicit: there is no default button, focus starts on Cancel,
/// so Enter cancels, and Turn on is the tonal button with no ↵ hint. Only
/// Turn on writes the consent record ([AutoTimesheetsControls
/// .consentAndTurnOn]); the second step only shows, and asks for Screen
/// Recording when its button is pressed. True when it was turned on.
Future<bool> showAutoTimesheetsConsent(
  BuildContext context, {
  AutoTimesheetsControls? controls,
}) async {
  final c = controls ?? context.read<Services>().autoTimesheets;
  final turnedOn = await showDialog<bool>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) => AutoTimesheetsConsentDialog(controls: c),
  );
  // Step 2 closed with Esc or a click outside: it was turned on already.
  return turnedOn ?? (c.consented && c.tracking.value);
}

/// The two steps in one route, so Done after Turn on is the same dialog.
class AutoTimesheetsConsentDialog extends StatefulWidget {
  const AutoTimesheetsConsentDialog({super.key, required this.controls});

  final AutoTimesheetsControls controls;

  @override
  State<AutoTimesheetsConsentDialog> createState() =>
      _AutoTimesheetsConsentDialogState();
}

class _AutoTimesheetsConsentDialogState
    extends State<AutoTimesheetsConsentDialog> {
  bool _on = false;
  bool _busy = false;

  Future<void> _turnOn() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.controls.consentAndTurnOn();
      await _started();
      _on = true;
    } finally {
      _busy = false;
      if (mounted) setState(() {});
    }
  }

  /// The recorder starts on its own turn, after the preference: the next step
  /// says whether it did, so it is given a moment to.
  Future<void> _started() async {
    final recorder = widget.controls.recorder;
    if (recorder.value.isOn) return;
    final settled = Completer<void>();
    void done() {
      if (!settled.isCompleted) settled.complete();
    }

    recorder.addListener(done);
    final limit = Timer(const Duration(seconds: 3), done);
    await settled.future;
    limit.cancel();
    recorder.removeListener(done);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: _on
            ? _PermissionsStep(controls: widget.controls)
            : _ConsentStep(
                controls: widget.controls,
                busy: _busy,
                onTurnOn: _turnOn,
              ),
      ),
    );
  }
}

class _ConsentStep extends StatelessWidget {
  const _ConsentStep({
    required this.controls,
    required this.busy,
    required this.onTurnOn,
  });

  final AutoTimesheetsControls controls;
  final bool busy;
  final VoidCallback onTurnOn;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    // No calendar to read on a PC, so no meetings to speak of.
    final meetings = deviceCalendarPlatform();
    final records = _Card(
      icon: Icon(Icons.check, size: 18, color: t.paid),
      title: context.tr('auto_timesheets_what_it_records'),
      items: [
        _Item(
          Icons.web_asset,
          context.tr('auto_timesheets_record_app'),
          context.tr('auto_timesheets_record_app_help'),
        ),
        _Item(
          Icons.notes,
          context.tr('auto_timesheets_record_titles'),
          context.tr('auto_timesheets_record_titles_help'),
        ),
        _Item(
          Icons.hourglass_empty,
          context.tr('auto_timesheets_note_away'),
          context.tr(recordingKey('auto_timesheets_note_away_help')),
        ),
        if (meetings)
          _Item(
            Icons.event_outlined,
            context.tr('auto_timesheets_record_meetings'),
            context.tr('auto_timesheets_record_meetings_help'),
          ),
      ],
    );
    final never = _Card(
      icon: Icon(Icons.block, size: 18, color: t.overdue),
      title: context.tr('auto_timesheets_never_records'),
      items: [
        _Item(Icons.block, context.tr('auto_timesheets_never_screen')),
        _Item(Icons.block, context.tr('auto_timesheets_never_keys')),
        _Item(Icons.block, context.tr('auto_timesheets_never_files')),
        _Item(
          Icons.block,
          context.tr('auto_timesheets_never_sites'),
          context.tr('auto_timesheets_never_sites_name_only'),
        ),
        _Item(
          Icons.block,
          context.tr('auto_timesheets_never_excluded'),
          context.tr('auto_timesheets_never_excluded_help'),
        ),
      ],
    );
    return _StepFrame(
      title: context.tr('auto_timesheets_consent_title'),
      intro: context.tr(recordingKey('auto_timesheets_consent_body')),
      body: [
        _Pair(start: records, end: never),
        SizedBox(height: InSpacing.lg(context)),
        _Promise(
          icon: Icons.pause,
          lead: context.tr('auto_timesheets_stop_title'),
          body: context.tr(recordingKey('auto_timesheets_stop_body')),
        ),
        SizedBox(height: InSpacing.md(context)),
        _Promise(
          icon: Icons.lock_outline,
          lead: context.tr(recordingKey('auto_timesheets_private_title')),
          body: [
            context.tr(recordingKey('auto_timesheets_private_body'), {
              'days': '${controls.retention}',
            }),
            if (controls.severalCompanies?.call() ?? false)
              context.tr('auto_timesheets_keep_companies'),
          ].join(' '),
        ),
      ],
      footerNote: context.tr('auto_timesheets_starts_now'),
      strongNote: true,
      // No default button: focus starts on Cancel, so Enter cancels, and
      // Turn on is tonal with no ↵ hint (UX review must-fix 6).
      actions: [
        OutlinedButton(
          key: const Key('auto_timesheets_cancel'),
          autofocus: true,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(64, 44),
            side: BorderSide(color: t.borderStrong),
          ),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.tr('cancel')),
        ),
        SizedBox(width: InSpacing.md(context)),
        FilledButton.tonal(
          key: const Key('auto_timesheets_turn_on'),
          // Said outright: the theme's accent fill would make it look like the
          // button Enter presses.
          style: FilledButton.styleFrom(
            minimumSize: const Size(64, 44),
            backgroundColor: t.accentSoft,
            foregroundColor: t.accentInk,
          ),
          onPressed: busy ? null : onTurnOn,
          child: Text(context.tr('auto_timesheets_turn_on')),
        ),
      ],
    );
  }
}

class _PermissionsStep extends StatefulWidget {
  const _PermissionsStep({required this.controls});

  final AutoTimesheetsControls controls;

  @override
  State<_PermissionsStep> createState() => _PermissionsStepState();
}

class _PermissionsStepState extends State<_PermissionsStep> {
  /// A PC asks nobody, so there they can always be read.
  bool? _titles = titlesNeedPermission ? null : true;

  /// Back from System Settings, where titles may just have been allowed.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _check);
    _check();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final readable = await widget.controls.titlesReadable();
    if (mounted) setState(() => _titles = readable ?? false);
  }

  Future<void> _ask() async {
    final granted = await widget.controls.askForTitles();
    if (!mounted) return;
    if (granted) {
      setState(() => _titles = true);
    } else {
      await _check();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: widget.controls.recorder,
      builder: (context, status, _) => _StepFrame(
        title: context.tr(
          status.isOn ? 'auto_timesheets_on_title' : 'auto_timesheets_failed',
        ),
        mark: status.isOn,
        announce: true,
        intro: context.tr(
          status.isOn
              ? 'auto_timesheets_on_body'
              : 'auto_timesheets_failed_body',
        ),
        body: [
          Semantics(
            header: true,
            headingLevel: 2,
            child: Text(
              context.tr('optional'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            context.tr('auto_timesheets_optional_help'),
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: context.inTheme.ink2),
          ),
          const SizedBox(height: 4),
          ValueListenableBuilder(
            valueListenable: widget.controls.titles,
            builder: (context, wanted, _) => _titlesRow(context, wanted),
          ),
          MeetingsSource(
            builder: (context, control, help) => Column(
              children: [
                const Divider(height: 1),
                _Source(
                  icon: Icons.event_outlined,
                  title: context.tr('auto_timesheets_note_meetings'),
                  help: help,
                  trailing: [control],
                ),
              ],
            ),
          ),
        ],
        footerNote: context.tr('auto_timesheets_change_later'),
        actions: [
          PrimaryDialogAction(
            label: context.tr('done'),
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
  }

  /// macOS allowing titles (for an earlier user of this Mac, say) is not this
  /// one wanting them: then it is a switch, off until they turn it on. Wanted
  /// and still not readable is either refused or waiting for a restart, which
  /// can't be told apart, so one text covers both.
  Widget _titlesRow(BuildContext context, bool wanted) {
    final (String help, List<Widget> trailing) = switch (_titles) {
      null => ('auto_timesheets_titles_ask', const []),
      true => (
        wanted
            ? recordingKey('auto_timesheets_titles_on')
            : recordingKey('auto_timesheets_titles_allowed'),
        [
          Semantics(
            label: context.tr('auto_timesheets_window_titles'),
            child: Switch(
              key: const Key('auto_timesheets_consent_titles_switch'),
              value: wanted,
              onChanged: widget.controls.setTitles,
            ),
          ),
        ],
      ),
      false when wanted => (
        'auto_timesheets_titles_waiting',
        [
          _button(
            'auto_timesheets_ask_titles',
            'auto_timesheets_open_system_settings',
            _ask,
          ),
          _button(
            'auto_timesheets_leave_titles_off',
            'auto_timesheets_leave_off',
            () => widget.controls.setTitles(false),
          ),
        ],
      ),
      false => (
        'auto_timesheets_titles_ask',
        [
          _button(
            'auto_timesheets_ask_titles',
            'auto_timesheets_allow_titles',
            _ask,
          ),
        ],
      ),
    };
    return _Source(
      icon: Icons.notes,
      title: context.tr('auto_timesheets_window_titles'),
      help: context.tr(help),
      trailing: trailing,
    );
  }

  Widget _button(String key, String label, VoidCallback onPressed) =>
      OutlinedButton(
        key: Key(key),
        style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
        onPressed: onPressed,
        child: Text(context.tr(label)),
      );
}

/// A step's frame: its title (the dialog's heading), the intro, the body
/// scrolling, and a footer with its note beside the buttons (above them when
/// narrow). No "Step 1 of 2": recording starts with the first.
class _StepFrame extends StatefulWidget {
  const _StepFrame({
    this.mark = false,
    this.announce = false,
    this.strongNote = false,
    required this.title,
    required this.intro,
    required this.body,
    required this.footerNote,
    required this.actions,
  });

  /// The sidebar's red dot before the title: it is recording.
  final bool mark;

  /// Read out when it takes the first step's place.
  final bool announce;

  /// The note is what pressing the button does.
  final bool strongNote;
  final String title;
  final String intro;
  final List<Widget> body;
  final String footerNote;
  final List<Widget> actions;

  @override
  State<_StepFrame> createState() => _StepFrameState();
}

class _StepFrameState extends State<_StepFrame> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    final pad = InSpacing.lg(context) + 8;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          // Always drawn when there is more below, or nobody would know.
          child: InScrollbar(
            controller: _scroll,
            thumbVisibility: true,
            child: SingleChildScrollView(
              controller: _scroll,
              padding: EdgeInsetsDirectional.fromSTEB(pad, pad, pad, pad),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    headingLevel: 1,
                    liveRegion: widget.announce,
                    child: Row(
                      children: [
                        if (widget.mark) ...[
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: t.overdue,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        Expanded(
                          child: Text(widget.title, style: text.headlineSmall),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.intro,
                    style: text.bodyLarge?.copyWith(color: t.ink2),
                  ),
                  SizedBox(height: InSpacing.lg(context)),
                  ...widget.body,
                ],
              ),
            ),
          ),
        ),
        Divider(height: 1, color: t.border),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(pad, 16, pad, 16),
          child: LayoutBuilder(
            builder: (context, box) {
              final note = Text(
                widget.footerNote,
                style: text.bodyMedium?.copyWith(
                  color: widget.strongNote ? t.ink : t.ink2,
                  fontWeight: widget.strongNote ? FontWeight.w600 : null,
                ),
              );
              final buttons = Row(
                mainAxisSize: MainAxisSize.min,
                children: widget.actions,
              );
              if (box.maxWidth < 520) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    note,
                    const SizedBox(height: 12),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: buttons,
                    ),
                  ],
                );
              }
              return Row(
                children: [
                  Expanded(child: note),
                  const SizedBox(width: 16),
                  buttons,
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Two cards side by side, stacked when narrow, the same height side by side.
class _Pair extends StatelessWidget {
  const _Pair({required this.start, required this.end});

  final Widget start;
  final Widget end;

  @override
  Widget build(BuildContext context) {
    final gap = InSpacing.md(context);
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              start,
              SizedBox(height: gap),
              end,
            ],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: start),
              SizedBox(width: gap),
              Expanded(child: end),
            ],
          ),
        );
      },
    );
  }
}

class _Item {
  const _Item(this.icon, this.title, [this.help]);
  final IconData icon;
  final String title;
  final String? help;
}

class _Card extends StatelessWidget {
  const _Card({required this.icon, required this.title, required this.items});

  final Widget icon;
  final String title;
  final List<_Item> items;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    return Container(
      padding: EdgeInsets.all(InSpacing.md(context)),
      decoration: BoxDecoration(
        color: t.surfaceAlt,
        border: Border.all(color: t.border),
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              icon,
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  header: true,
                  headingLevel: 2,
                  child: Text(
                    title,
                    style: text.titleSmall?.copyWith(color: t.ink2),
                  ),
                ),
              ),
            ],
          ),
          for (final item in items) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(item.icon, size: 18, color: t.ink3),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item.title, style: text.bodyMedium),
                      if (item.help case final help?)
                        Text(
                          help,
                          style: text.bodySmall?.copyWith(color: t.ink3),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Promise extends StatelessWidget {
  const _Promise({required this.icon, required this.lead, required this.body});

  final IconData icon;
  final String lead;
  final String body;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Icon(icon, size: 18, color: t.ink2),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: lead,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const TextSpan(text: ' '),
                TextSpan(text: body),
              ],
            ),
            style: text.bodyMedium?.copyWith(color: t.ink),
          ),
        ),
      ],
    );
  }
}

class _Source extends StatelessWidget {
  const _Source({
    required this.icon,
    required this.title,
    required this.help,
    required this.trailing,
  });

  final IconData icon;
  final String title;
  final String help;

  /// Beside the words, one above the other; under them, in a row, when
  /// narrow.
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final text = Theme.of(context).textTheme;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: text.titleSmall?.copyWith(color: t.ink)),
        const SizedBox(height: 2),
        Text(help, style: text.bodyMedium?.copyWith(color: t.ink2)),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 520;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(icon, size: 20, color: t.ink3),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: narrow
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          words,
                          const SizedBox(height: 10),
                          Wrap(spacing: 8, runSpacing: 8, children: trailing),
                        ],
                      )
                    : words,
              ),
              if (!narrow) ...[
                const SizedBox(width: 16),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: 8,
                  children: trailing,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
