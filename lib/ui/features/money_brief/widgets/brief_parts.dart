import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/back_dismissible_menu_anchor.dart';
import 'package:admin/ui/core/widgets/link_text.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';

/// What one entry of a ⋮ says and does.
typedef BriefMenuItem = ({String label, IconData icon, VoidCallback onTap});

/// The square a row's icon button takes.
double get kBriefTarget => Env.isTouchPrimary ? InSizes.touchTarget : 36;

/// One card of the money brief: a heading, and rows under rules.
class BriefCard extends StatelessWidget {
  const BriefCard({
    super.key,
    required this.title,
    this.count,
    this.total,
    this.totalColor,
    required this.children,
    this.fills = false,
  });

  final String title;
  final int? count;

  /// A formatted amount at the end of the heading.
  final String? total;
  final Color? totalColor;
  final List<Widget> children;

  /// Take the height it is given: the last card of a column ends level with
  /// the column beside it.
  final bool fills;

  Widget _heading(BuildContext context) {
    final title = Row(
      children: [
        Flexible(child: BriefHeading(this.title)),
        if (count case final n?) ...[const SizedBox(width: 8), BriefCount(n)],
      ],
    );
    final t = total ?? '';
    if (t.isEmpty) return title;
    final sum = LtrText(
      t,
      style: moneyTextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: totalColor ?? context.inTheme.ink,
      ),
    );
    if (briefStacks(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [title, const SizedBox(height: 4), sum],
      );
    }
    return Row(
      children: [
        Expanded(child: title),
        const SizedBox(width: 8),
        sum,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return BriefSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: fills ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              briefPad(context),
              12,
              briefPad(context),
              10,
            ),
            child: _heading(context),
          ),
          for (final child in children) ...[
            Divider(height: 1, thickness: 1, color: tokens.border),
            child,
          ],
        ],
      ),
    );
  }
}

/// Beside a name at twice the size there is no room for an amount: it goes
/// under it instead of cutting either.
bool briefStacks(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) > 14 * 1.4;

double briefPad(BuildContext context) => InSpacing.lg(context) + 2;

/// A card's edge and ground, with a local [Material] for its rows' ink.
class BriefSurface extends StatelessWidget {
  const BriefSurface({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Material(
      color: tokens.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(InRadii.r3),
        side: BorderSide(color: tokens.border),
      ),
      child: child,
    );
  }
}

class BriefHeading extends StatelessWidget {
  const BriefHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    headingLevel: 2,
    child: Text(
      text,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: context.inTheme.ink,
      ),
    ),
  );
}

class BriefCount extends StatelessWidget {
  const BriefCount(this.count, {super.key});

  final int count;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
    decoration: BoxDecoration(
      color: context.inTheme.surfaceAlt,
      borderRadius: BorderRadius.circular(InRadii.r1),
    ),
    child: Text(
      '$count',
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: context.inTheme.ink2,
      ),
    ),
  );
}

/// One row: who, a line on it, an amount, and what can be done. The whole row
/// is one target that opens the record; the buttons at its end are their own.
class BriefRow extends StatelessWidget {
  const BriefRow({
    super.key,
    required this.name,
    required this.detail,
    this.leading,
    this.amount = '',
    this.onTap,
    this.menu = const [],
    this.quick,
    this.onMenu,
  });

  final String name;

  /// The second line; a span so one part of it can stand out.
  final InlineSpan detail;
  final Widget? leading;
  final String amount;
  final VoidCallback? onTap;
  final List<BriefMenuItem> menu;

  /// The first entry of [menu] as a button of its own, on a wide pane.
  final BriefMenuItem? quick;
  final ValueChanged<bool>? onMenu;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final money = amount.isEmpty
        ? null
        : LtrText(
            amount,
            textAlign: TextAlign.end,
            style: moneyTextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: tokens.ink,
            ),
          );
    final stacks = briefStacks(context);
    final body = Row(
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: 20)],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: tokens.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text.rich(
                detail,
                maxLines: stacks ? 4 : 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: tokens.ink3),
              ),
              if (stacks && money != null) ...[
                const SizedBox(height: 2),
                money,
              ],
            ],
          ),
        ),
        if (!stacks && money != null) ...[
          const SizedBox(width: InSpacing.sm),
          money,
        ],
      ],
    );
    return Row(
      children: [
        Expanded(
          child: MergeSemantics(
            child: Semantics(
              button: onTap != null,
              child: InkWell(
                onTap: onTap,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 52),
                  child: Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(
                      briefPad(context),
                      8,
                      menu.isEmpty ? briefPad(context) : 4,
                      8,
                    ),
                    child: body,
                  ),
                ),
              ),
            ),
          ),
        ),
        if (quick case final q?)
          SizedBox.square(
            dimension: kBriefTarget,
            child: IconButton(
              tooltip: q.label,
              icon: Icon(q.icon, size: 20),
              color: tokens.ink2,
              padding: EdgeInsets.zero,
              style: const ButtonStyle(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: q.onTap,
            ),
          ),
        if (menu.isNotEmpty) ...[
          BriefMenu(items: menu, onOpen: onMenu, about: name),
          SizedBox(width: briefPad(context) - 12),
        ],
      ],
    );
  }
}

/// The ⋮ of a row or of the lead.
class BriefMenu extends StatelessWidget {
  const BriefMenu({
    super.key,
    required this.items,
    this.onOpen,
    required this.about,
  });

  final List<BriefMenuItem> items;

  /// Told as it opens and closes: nothing moves under an open menu.
  final ValueChanged<bool>? onOpen;

  /// Whose menu it is, for a screen reader.
  final String about;

  @override
  Widget build(BuildContext context) => BackDismissibleMenuAnchor(
    consumeOutsideTap: true,
    onShowing: onOpen,
    menuChildren: [
      for (final item in items)
        MenuItemButton(
          leadingIcon: Icon(item.icon, size: 18),
          onPressed: item.onTap,
          child: Text(item.label),
        ),
    ],
    builder: (context, controller, _) => SizedBox.square(
      dimension: kBriefTarget,
      child: IconButton(
        tooltip: context.tr('more_actions'),
        icon: Icon(Icons.more_vert, size: 20, semanticLabel: about),
        color: context.inTheme.ink3,
        padding: EdgeInsets.zero,
        style: const ButtonStyle(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: () =>
            controller.isOpen ? controller.close() : controller.open(),
      ),
    ),
  );
}

/// A link under a card's rows.
class BriefFooterLink extends StatelessWidget {
  const BriefFooterLink({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: kBriefTarget),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: briefPad(context)),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: LinkText(
            label: label,
            color: context.inTheme.accentInk,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: context.inTheme.accentInk,
            ),
          ),
        ),
      ),
    ),
  );
}
