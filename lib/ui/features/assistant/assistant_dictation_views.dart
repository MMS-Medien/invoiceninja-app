import 'dart:async';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/services/dictation.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/document_capture.dart'
    show openAppSettingsPage;
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/features/assistant/assistant_dictation.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Beside Send: the microphone, and a check mark while it listens (never the
/// square that stops a reply).
class DictationButton extends StatelessWidget {
  const DictationButton({
    super.key,
    required this.listening,
    required this.style,
    required this.onPressed,
  });

  final bool listening;
  final ButtonStyle style;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return IconButton(
      // One button in both states, so focus stays on it.
      key: const Key('assistant_dictate'),
      style: style.copyWith(
        backgroundColor: WidgetStatePropertyAll(
          listening ? theme.accentSoft : null,
        ),
        foregroundColor: WidgetStatePropertyAll(
          listening ? theme.accentInk : theme.ink2,
        ),
      ),
      tooltip: context.tr(listening ? 'done' : 'assistant_dictate'),
      icon: Icon(listening ? Icons.check : Icons.mic_none, size: 20),
      onPressed: onPressed,
    );
  }
}

/// The line over the composer: that it is listening, or why nothing came.
class DictationNote extends StatelessWidget {
  const DictationNote({super.key, required this.dictation});

  final AssistantDictation dictation;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    if (dictation.isListening) {
      return Padding(
        padding: const EdgeInsets.only(bottom: InSpacing.sm),
        child: Row(
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: theme.overdue,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: InSpacing.sm),
            Flexible(
              child: Text(
                context.tr('assistant_listening'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: theme.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: InSpacing.sm),
            if (InMotion.of(context).enabled)
              ExcludeSemantics(child: _LevelBars(level: dictation.level)),
          ],
        ),
      );
    }
    final problem = dictation.problem;
    final message = switch (problem) {
      DictationEnd.nothing => 'assistant_dictate_nothing',
      DictationEnd.denied => 'assistant_dictate_denied',
      DictationEnd.off => 'assistant_dictate_off',
      DictationEnd.failed => 'assistant_dictate_failed',
      DictationEnd.done || null => null,
    };
    if (message == null) return const SizedBox.shrink();
    final mac = defaultTargetPlatform == TargetPlatform.macOS;
    final settings =
        problem == DictationEnd.denied || (problem == DictationEnd.off && mac);
    return Padding(
      padding: const EdgeInsets.only(bottom: InSpacing.xs),
      child: Semantics(
        liveRegion: true,
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: InSpacing.xs,
          children: [
            Text(
              context.tr(message),
              style: TextStyle(fontSize: 13, color: theme.ink2),
            ),
            if (settings)
              TextButton(
                onPressed: () => unawaited(
                  _openSettings(
                    speech: dictation.status.speechBlocked,
                    keyboard: problem == DictationEnd.off,
                  ),
                ),
                child: Text(
                  context.tr(
                    mac ? 'meetings_open_system_settings' : 'open_settings',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> _openSettings({
  required bool speech,
  required bool keyboard,
}) async {
  if (defaultTargetPlatform != TargetPlatform.macOS) {
    return openAppSettingsPage();
  }
  final pane = keyboard
      ? 'com.apple.Keyboard-Settings.extension'
      : 'com.apple.preference.security?'
            '${speech ? 'Privacy_SpeechRecognition' : 'Privacy_Microphone'}';
  try {
    await launchUrl(Uri.parse('x-apple.systempreferences:$pane'));
  } catch (_) {
    // Nowhere better to send them: the line says what is off.
  }
}

/// How loud the last second was, newest at the end: proof that it hears.
class _LevelBars extends StatefulWidget {
  const _LevelBars({required this.level});

  final ValueListenable<double> level;

  @override
  State<_LevelBars> createState() => _LevelBarsState();
}

class _LevelBarsState extends State<_LevelBars> {
  static const _count = 14;
  final List<double> _heights = List.filled(_count, 0, growable: true);

  @override
  void initState() {
    super.initState();
    widget.level.addListener(_add);
  }

  @override
  void didUpdateWidget(_LevelBars old) {
    super.didUpdateWidget(old);
    if (identical(old.level, widget.level)) return;
    old.level.removeListener(_add);
    widget.level.addListener(_add);
  }

  @override
  void dispose() {
    widget.level.removeListener(_add);
    super.dispose();
  }

  void _add() => setState(
    () => _heights
      ..removeAt(0)
      ..add(widget.level.value),
  );

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: SizedBox(
      height: 18,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 2.5,
        children: [
          for (final h in _heights)
            Container(
              width: 3,
              height: 3 + 15 * h,
              decoration: BoxDecoration(
                color: context.inTheme.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      ),
    ),
  );
}

/// What dictating does with the user's voice, once, before the system asks.
/// One way on, as Apple requires of a screen ahead of its own question;
/// dismissing it asks nothing.
Future<bool> showDictationNotice(
  BuildContext context, {
  required bool onDevice,
}) async {
  final phone =
      Env.isTouchPrimary && MediaQuery.sizeOf(context).shortestSide < 600;
  final agreed = phone
      ? await showModalBottomSheet<bool>(
          context: context,
          anchorPoint: foldAnchorPoint(context),
          useRootNavigator: true,
          isScrollControlled: true,
          useSafeArea: true,
          builder: (ctx) => SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: _NoticeIcon(theme: ctx.inTheme),
                  ),
                  const SizedBox(height: 12),
                  _title(ctx, 19),
                  const SizedBox(height: InSpacing.sm),
                  _NoticeBody(onDevice: onDevice),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: Text(ctx.tr('continue')),
                  ),
                ],
              ),
            ),
          ),
        )
      : await showDialog<bool>(
          context: context,
          anchorPoint: foldAnchorPoint(context),
          builder: (ctx) => AlertDialog(
            scrollable: true,
            icon: Align(
              alignment: AlignmentDirectional.centerStart,
              child: _NoticeIcon(theme: ctx.inTheme),
            ),
            title: Align(
              alignment: AlignmentDirectional.centerStart,
              child: _title(ctx, null),
            ),
            content: SizedBox(
              width: 380,
              child: _NoticeBody(onDevice: onDevice),
            ),
            actions: [
              PrimaryDialogAction(
                label: ctx.tr('continue'),
                onPressed: () => Navigator.of(ctx).pop(true),
              ),
            ],
          ),
        );
  return agreed ?? false;
}

Widget _title(BuildContext context, double? size) => Semantics(
  header: true,
  headingLevel: 1,
  child: Text(
    context.tr('assistant_dictate_title'),
    style: size == null
        ? null
        : TextStyle(
            fontSize: size,
            fontWeight: FontWeight.w600,
            color: context.inTheme.ink,
          ),
  ),
);

class _NoticeIcon extends StatelessWidget {
  const _NoticeIcon({required this.theme});

  final InTheme theme;

  @override
  Widget build(BuildContext context) => Container(
    width: 46,
    height: 46,
    decoration: BoxDecoration(
      color: theme.accentSoft,
      borderRadius: BorderRadius.circular(InRadii.r3),
    ),
    child: Icon(Icons.mic, size: 26, color: theme.accentInk),
  );
}

class _NoticeBody extends StatelessWidget {
  const _NoticeBody({required this.onDevice});

  final bool onDevice;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: context.inTheme.ink2,
      fontSize: 15,
      height: 1.4,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: InSpacing.sm,
      children: [
        Text(context.tr('assistant_dictate_check'), style: style),
        Text(
          context.tr(
            onDevice
                ? 'assistant_dictate_on_device'
                : defaultTargetPlatform == TargetPlatform.android
                ? 'assistant_dictate_by_phone'
                : 'assistant_dictate_by_apple',
          ),
          style: style,
        ),
      ],
    );
  }
}
