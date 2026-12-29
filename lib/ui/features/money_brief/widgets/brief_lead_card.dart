import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/ui/core/widgets/link_text.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/money_brief/brief_words.dart';
import 'package:admin/ui/features/money_brief/view_models/money_brief_view_model.dart';
import 'package:admin/ui/features/money_brief/widgets/brief_parts.dart';

/// The client to start with: who, how much, how late, and the one thing to do
/// about it (docs/money-brief.md § The page).
class BriefLeadCard extends StatelessWidget {
  const BriefLeadCard({
    super.key,
    required this.row,
    required this.words,
    required this.menu,
    required this.primary,
    required this.width,
    this.secondary,
    this.handover,
    this.note,
    this.stale = false,
    this.onOpen,
    this.onOutbox,
    this.onMenu,
    this.wide = false,
  });

  final BriefClientRow row;
  final BriefWords words;
  final List<BriefMenuItem> menu;

  /// Null for a user with nothing to do about it.
  final BriefMenuItem? primary;
  final BriefMenuItem? secondary;

  /// A reminder of theirs just sent: the button says how it went.
  final BriefHandover? handover;

  /// Money of theirs to look at first.
  final String? note;

  /// The figures are not from today.
  final bool stale;
  final VoidCallback? onOpen;
  final VoidCallback? onOutbox;
  final ValueChanged<bool>? onMenu;

  /// Room for the buttons beside the amount, when the words leave any.
  final bool wide;

  /// The card's own: handed down, since under the `IntrinsicHeight` that ends
  /// the two columns level nothing here may ask for its constraints.
  final double width;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final muted = TextStyle(fontSize: 13, height: 1.4, color: tokens.ink3);
    final amount = words.money(row.amount, row.currencyId);
    final figure = amount.isEmpty
        ? const SizedBox.shrink()
        : FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: LtrText(
              amount,
              style: moneyTextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w600,
                letterSpacing: -1,
                height: 1.15,
                color: tokens.ink,
              ),
            ),
          );
    final facts = Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: words.late(row.daysLate),
            style: TextStyle(
              color: tokens.overdue,
              fontWeight: FontWeight.w600,
            ),
          ),
          TextSpan(text: ' · ${words.invoices(row)} · ${words.fact(row)}'),
        ],
      ),
      style: muted,
    );
    final room = width - 34;
    final buttons = _buttonsWidth(context);
    final inline =
        wide &&
        buttons +
                24 +
                _widthOf(context, amount, moneyTextStyle(fontSize: 32)) <=
            room;
    return BriefSurface(
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    headingLevel: 2,
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: LinkText(
                        label: row.clientName,
                        onTap: onOpen,
                        color: tokens.ink,
                        hoverColor: tokens.accentInk,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: tokens.ink,
                        ),
                      ),
                    ),
                  ),
                ),
                if (menu.isNotEmpty)
                  Transform.translate(
                    offset: Offset(
                      Directionality.of(context) == TextDirection.rtl
                          ? -12
                          : 12,
                      0,
                    ),
                    child: BriefMenu(
                      items: menu,
                      onOpen: onMenu,
                      about: row.clientName,
                    ),
                  ),
              ],
            ),
            if (inline)
              Row(
                children: [
                  Expanded(child: figure),
                  ..._buttons(context, inline: true),
                ],
              )
            else
              Align(alignment: AlignmentDirectional.centerStart, child: figure),
            const SizedBox(height: 6),
            facts,
            if (row.send == BriefSend.notSent)
              _Line(
                icon: Icons.error_outline,
                color: tokens.overdue,
                text: words.tr('brief_not_sent'),
                link: words.tr('review'),
                onTap: onOutbox,
              ),
            if (note case final n?)
              _Line(
                icon: Icons.account_balance_wallet_outlined,
                color: tokens.warningInk,
                text: n,
              ),
            if (stale)
              _Line(
                icon: Icons.history,
                color: tokens.warningInk,
                text: words.tr('brief_check_payments'),
              ),
            if (!inline && (primary != null || secondary != null)) ...[
              const SizedBox(height: 14),
              _bar(context, stacks: buttons > room),
            ],
          ],
        ),
      ),
    );
  }

  static double _widthOf(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// Both buttons and the gap between them, in the words of the language.
  double _buttonsWidth(BuildContext context) {
    final style = Theme.of(context).textTheme.labelLarge ?? const TextStyle();
    return [
      if (primary case final p?)
        math.max(200, _widthOf(context, p.label, style) + 28 + 18 + 10),
      if (secondary case final s?) _widthOf(context, s.label, style) + 30 + 8,
    ].fold(0, (a, b) => a + b);
  }

  /// Side by side, or one over the other where the words are too wide to be.
  Widget _bar(BuildContext context, {required bool stacks}) {
    final buttons = _buttons(context, inline: false);
    if (buttons.length < 2) return Row(children: [Expanded(child: buttons[0])]);
    if (stacks) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [buttons[0], const SizedBox(height: 8), buttons[1]],
      );
    }
    return Row(
      children: [
        Expanded(child: buttons[0]),
        const SizedBox(width: 8),
        buttons[1],
      ],
    );
  }

  List<Widget> _buttons(BuildContext context, {required bool inline}) {
    final tokens = context.inTheme;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(InRadii.r2),
    );
    final height = InSizes.touchTarget;
    final said = switch (handover) {
      BriefHandover.reminded => (
        Icons.check_circle_outline,
        words.tr('brief_reminded'),
      ),
      BriefHandover.queued => (
        Icons.schedule_send_outlined,
        words.tr('brief_waiting_to_send'),
      ),
      BriefHandover.sending => (
        Icons.schedule_send_outlined,
        words.tr('sending'),
      ),
      null => null,
    };
    final p = primary;
    final filled = p == null && said == null
        ? null
        : FilledButton.icon(
            key: const ValueKey('brief_primary'),
            style: FilledButton.styleFrom(
              minimumSize: Size(inline ? 200 : 64, height),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: shape,
              disabledBackgroundColor: handover == BriefHandover.reminded
                  ? tokens.paidSoft
                  : null,
              disabledForegroundColor: handover == BriefHandover.reminded
                  ? tokens.paidInk
                  : null,
            ),
            onPressed: said == null ? p!.onTap : null,
            icon: Icon(said?.$1 ?? p!.icon, size: 18),
            label: Text(
              said?.$2 ?? p!.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          );
    final s = said == null ? secondary : null;
    final outlined = s == null
        ? null
        : OutlinedButton(
            key: const ValueKey('brief_secondary'),
            style: OutlinedButton.styleFrom(
              minimumSize: Size(64, height),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              foregroundColor: tokens.ink,
              side: BorderSide(color: tokens.borderStrong),
              shape: shape,
            ),
            onPressed: s.onTap,
            child: Text(s.label, maxLines: 1, overflow: TextOverflow.ellipsis),
          );
    if (!inline) return [?filled, ?outlined];
    return [
      if (outlined != null) ...[const SizedBox(width: 8), outlined],
      if (filled != null) ...[const SizedBox(width: 8), filled],
    ];
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.icon,
    required this.color,
    required this.text,
    this.link,
    this.onTap,
  });

  final IconData icon;
  final Color color;
  final String text;
  final String? link;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            text,
            style: TextStyle(fontSize: 13, color: context.inTheme.ink2),
          ),
        ),
        if (link case final l?) ...[
          const SizedBox(width: 6),
          LinkText(
            label: l,
            onTap: onTap,
            color: context.inTheme.accentInk,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.inTheme.accentInk,
            ),
          ),
        ],
      ],
    ),
  );
}
