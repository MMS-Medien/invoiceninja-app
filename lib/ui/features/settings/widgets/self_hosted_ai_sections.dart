import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/version.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/self_hosted_ai.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/copyable_value.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/status_pill.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';

/// Between a card's steps: more than the gap inside one, so they read apart.
const double _kStepGap = 16;

/// Setting up the AI assistant on a self-hosted server: what it is, the lines
/// for the server's `.env`, and Check. [enabledChild] (the company's switch)
/// takes the steps' place once the server is ready.
class SelfHostedAssistantSection extends StatefulWidget {
  const SelfHostedAssistantSection({
    super.key,
    required this.state,
    required this.origins,
    required this.onCheck,
    this.serverVersion,
    this.enabledChild,
    this.menuSwitch,
    this.onOpen,
    this.isOn = false,
  });

  final SelfHostedAiState state;

  /// Where a browser runs this app from, for `MCP_ALLOWED_ORIGINS`.
  final String origins;

  /// Asks the server again, throwing where it can't be reached; the page
  /// rebuilds with what it says.
  final Future<void> Function() onCheck;
  final String? serverVersion;
  final Widget? enabledChild;

  /// Keeps or hides the side menu's row while this isn't set up.
  final Widget? menuSwitch;

  /// Opens the assistant, where this user has it.
  final VoidCallback? onOpen;

  /// Whether the company has it on.
  final bool isOn;

  @override
  State<SelfHostedAssistantSection> createState() =>
      _SelfHostedAssistantSectionState();
}

enum _Check { none, running, answered, unreachable }

class _SelfHostedAssistantSectionState
    extends State<SelfHostedAssistantSection> {
  _Check _check = _Check.none;

  Future<void> _run() async {
    if (_check == _Check.running) return;
    setState(() => _check = _Check.running);
    var result = _Check.answered;
    try {
      await widget.onCheck();
    } catch (_) {
      result = _Check.unreachable;
    }
    if (mounted) setState(() => _check = result);
  }

  @override
  void didUpdateWidget(SelfHostedAssistantSection old) {
    super.didUpdateWidget(old);
    // The steps give way to a switch, which may be above what is on screen.
    if (_check != _Check.none &&
        old.state.assistant != SelfHostedAiStep.ready &&
        widget.state.assistant == SelfHostedAiStep.ready) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          Scrollable.ensureVisible(
            context,
            duration: InMotion.of(context)(InMotion.base),
          ),
        );
        Notify.success(context, context.tr('ai_now_ready'));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final (label, fg, bg) = switch (widget.state.assistant) {
      SelfHostedAiStep.ready when widget.isOn => (
        'ai_on',
        tokens.paid,
        tokens.paidSoft,
      ),
      SelfHostedAiStep.ready => ('ai_ready', tokens.accent, tokens.accentSoft),
      SelfHostedAiStep.updateServer => (
        'ai_update_needed',
        tokens.draft,
        tokens.draftSoft,
      ),
      SelfHostedAiStep.setUp => (
        'ai_not_set_up',
        tokens.draft,
        tokens.draftSoft,
      ),
    };
    return FormSection(
      title: context.tr('assistant'),
      description: context.tr('ai_assistant_intro'),
      trailing: StatusPill(label: context.tr(label), fgColor: fg, bgColor: bg),
      spacing: _kStepGap,
      children: switch (widget.state.assistant) {
        SelfHostedAiStep.ready => [
          ?widget.enabledChild,
          if (widget.onOpen case final open? when widget.isOn)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(64, 40),
                ),
                onPressed: open,
                child: Text(context.tr('ai_open_assistant')),
              ),
            ),
        ],
        SelfHostedAiStep.updateServer => [
          Text(
            [
              context.tr('ai_needs_server', {
                'version': ServerFeatures.assistant,
              }),
              if (widget.serverVersion?.trim() case final v? when v.isNotEmpty)
                context.tr('ai_server_now', {'version': v}),
            ].join(' '),
          ),
          _checker(context),
        ],
        SelfHostedAiStep.setUp => [
          Text(context.tr('ai_server_access')),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => unawaited(
                copyToClipboard(
                  context,
                  _steps(context),
                  label: context.tr('ai_copy_steps'),
                ),
              ),
              icon: const Icon(Icons.copy_outlined, size: 18),
              label: Text(context.tr('ai_copy_steps')),
            ),
          ),
          AiSetupStep(number: 1, text: context.tr('ai_step_key')),
          AiSetupStep(
            number: 2,
            text: context.tr('ai_step_env'),
            child: AiCodeBlock(assistantEnvLines(widget.origins)),
          ),
          AiSetupStep(
            number: 3,
            text: context.tr('ai_step_load'),
            child: const _LoadCommands(),
          ),
          AiSetupStep(
            number: 4,
            text: context.tr('ai_step_check'),
            child: _checker(context),
          ),
          AiSetupNote(context.tr('ai_assistant_data_note')),
          ?widget.menuSwitch,
        ],
      },
    );
  }

  Widget _checker(BuildContext context) {
    final problem = switch (_check) {
      _Check.none || _Check.running => null,
      _Check.unreachable => 'ai_check_unreachable',
      _Check.answered
          when widget.state.assistant == SelfHostedAiStep.updateServer =>
        'ai_check_still_old',
      _Check.answered => switch (widget.state.reason) {
        AssistantUnavailableReason.mcpOff => 'ai_check_mcp_off',
        AssistantUnavailableReason.webOrigin => 'ai_check_origin',
        AssistantUnavailableReason.noKey => 'ai_check_no_key',
        _ => 'ai_check_other',
      },
    };
    final running = _check == _Check.running;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.tonal(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: running ? null : () => unawaited(_run()),
            child: Text(
              running
                  ? '${context.tr('checking')}…'
                  : context.tr(
                      _check == _Check.none ? 'ai_check' : 'ai_check_again',
                    ),
            ),
          ),
        ),
        if (problem != null) ...[
          const SizedBox(height: InSpacing.sm),
          Semantics(
            liveRegion: true,
            child: AiSetupNote(context.tr(problem), warning: true),
          ),
        ],
      ],
    );
  }

  /// The part done on the server, for whoever looks after it.
  String _steps(BuildContext context) => [
    '1. ${context.tr('ai_step_key')}',
    '2. ${context.tr('ai_step_env')}\n\n${assistantEnvLines(widget.origins)}',
    '3. ${context.tr('ai_step_load')}\n\n'
        '${context.tr('ai_with_docker')}:\n$kLoadEnvDockerCommand\n\n'
        '${context.tr('ai_without_docker')}:\n$kLoadEnvCommand',
  ].join('\n\n');
}

/// Connecting an AI app of the user's own to the server's MCP endpoint.
class SelfHostedMcpSection extends StatelessWidget {
  const SelfHostedMcpSection({
    super.key,
    required this.state,
    required this.serverUrl,
    required this.onOpenTokens,
    this.serverVersion,
  });

  final SelfHostedAiState state;
  final String serverUrl;
  final String? serverVersion;
  final VoidCallback onOpenTokens;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final on = state.mcpOn;
    final address = mcpAddress(serverUrl);
    // The assistant's own steps, above, say how to load a change.
    final stepsAbove = state.assistant == SelfHostedAiStep.setUp;
    var n = 0;
    return FormSection(
      title: context.tr('mcp_section'),
      description: context.tr('mcp_intro'),
      spacing: _kStepGap,
      trailing: on == null
          ? null
          : StatusPill(
              label: context.tr(on ? 'mcp_on' : 'mcp_off'),
              fgColor: on ? tokens.paid : tokens.draft,
              bgColor: on ? tokens.paidSoft : tokens.draftSoft,
            ),
      children: [
        if (mcpNeedsUpdate(serverVersion))
          Text(context.tr('mcp_needs_server', {'version': ServerFeatures.mcp}))
        else ...[
          AiSetupNote(context.tr('mcp_warning'), warning: true),
          if (on != true)
            AiSetupStep(
              number: ++n,
              text: context.tr(
                stepsAbove ? 'mcp_step_env' : 'mcp_step_env_alone',
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const AiCodeBlock('MCP_ENABLED=true'),
                  if (!stepsAbove) ...[
                    const SizedBox(height: InSpacing.sm),
                    const _LoadCommands(),
                  ],
                ],
              ),
            ),
          AiSetupStep(
            number: ++n,
            text: context.tr('mcp_step_token'),
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: onOpenTokens,
              child: Text(context.tr('api_tokens')),
            ),
          ),
          AiSetupStep(
            number: ++n,
            text: context.tr('mcp_step_connect'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _LabeledCode('mcp_claude_code', claudeCodeCommand(address)),
                const SizedBox(height: InSpacing.sm),
                _LabeledCode('mcp_other_apps', address),
                const SizedBox(height: InSpacing.sm),
                Text(
                  context.tr('mcp_no_header'),
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.45,
                    color: tokens.ink2,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// How the server reads its changed `.env`: one of the two.
class _LoadCommands extends StatelessWidget {
  const _LoadCommands();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _LabeledCode('ai_with_docker', kLoadEnvDockerCommand),
      SizedBox(height: InSpacing.sm),
      _LabeledCode('ai_without_docker', kLoadEnvCommand),
    ],
  );
}

class _LabeledCode extends StatelessWidget {
  const _LabeledCode(this.labelKey, this.code);

  final String labelKey;
  final String code;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        context.tr(labelKey),
        style: TextStyle(
          fontSize: 13,
          height: 1.45,
          fontWeight: FontWeight.w500,
          color: context.inTheme.ink2,
        ),
      ),
      const SizedBox(height: InSpacing.xs),
      AiCodeBlock(code),
    ],
  );
}

/// A numbered step, with what it needs under it.
class AiSetupStep extends StatelessWidget {
  const AiSetupStep({
    super.key,
    required this.number,
    required this.text,
    this.child,
  });

  final int number;
  final String text;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: tokens.surfaceAlt,
            border: Border.all(color: tokens.borderStrong),
            borderRadius: BorderRadius.circular(InRadii.r1),
          ),
          child: Text(
            '$number',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: tokens.ink2,
            ),
          ),
        ),
        SizedBox(width: InSpacing.md(context)),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: const TextStyle(height: 1.45)),
              if (child case final child?) ...[
                const SizedBox(height: InSpacing.sm),
                child,
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Lines for a terminal or a file, with Copy. Left to right in every language,
/// and wrapped rather than cut.
class AiCodeBlock extends StatelessWidget {
  const AiCodeBlock(this.code, {super.key});

  final String code;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsetsDirectional.only(start: 12),
      decoration: BoxDecoration(
        color: tokens.surfaceAlt,
        border: Border.all(color: tokens.border),
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: SelectableText(
                code,
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 12.5,
                  height: 1.6,
                  color: tokens.ink,
                ),
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.standard,
            style: IconButton.styleFrom(
              minimumSize: Size.square(InSizes.touchTarget),
            ),
            tooltip: context.tr('copy'),
            icon: Icon(Icons.copy_outlined, size: 18, color: tokens.ink3),
            onPressed: () => unawaited(copyToClipboard(context, code)),
          ),
        ],
      ),
    );
  }
}

class AiSetupNote extends StatelessWidget {
  const AiSetupNote(this.text, {super.key, this.warning = false});

  final String text;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: warning ? tokens.warningSoft : tokens.surfaceAlt,
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            warning ? Icons.warning_amber_outlined : Icons.info_outline,
            size: 18,
            color: warning ? tokens.warning : tokens.ink3,
          ),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 13, height: 1.45, color: tokens.ink2),
            ),
          ),
        ],
      ),
    );
  }
}
