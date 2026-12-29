import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/models/domain/tag.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/scroll_edge_fades.dart';
import 'package:admin/ui/core/widgets/tag_pill.dart';

/// The Add Items picker's row of product tags, scrolled sideways: a tap shows
/// only the products with that tag, another tap puts them back. Several are
/// "any of these", as in the Products list's Tags filter
/// (docs/local-search-matching.md).
///
/// The icon in front stays put while the tags scroll and turns into the ✕
/// that clears them, so a chosen tag scrolled out of sight can still be
/// noticed and undone, and choosing one moves nothing under the finger.
class ProductTagStrip extends StatefulWidget {
  const ProductTagStrip({
    super.key,
    required this.tags,
    required this.selected,
    required this.onToggle,
    required this.onClear,
    required this.color,
  });

  final List<Tag> tags;

  /// Ids of the chosen tags.
  final Set<String> selected;
  final ValueChanged<String> onToggle;
  final VoidCallback onClear;

  /// What the strip is drawn on: its edges fade into it.
  final Color color;

  /// The row's height: a full touch target, or a pointer's smaller one.
  static double get _height => Env.isTouchPrimary ? 44 : 36;

  /// The row's height in [context]: the names grow with the text size, and
  /// the row with them.
  static double heightOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(_height).clamp(_height, 72);

  @override
  State<ProductTagStrip> createState() => _ProductTagStripState();
}

class _ProductTagStripState extends State<ProductTagStrip> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// A mouse wheel only turns one way, and nothing else here scrolls: over
  /// the strip it moves the tags.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dx != 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!_scroll.hasClients) return;
      final position = _scroll.position;
      _scroll.jumpTo(
        (position.pixels + event.scrollDelta.dy).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final height = ProductTagStrip._height;
    // Part of the search field as far as focus goes: a click on a tag leaves
    // the caret where it is, so typing goes on narrowing the list.
    return TextFieldTapRegion(
      child: SizedBox(
        height: ProductTagStrip.heightOf(context),
        child: Row(
          children: [
            SizedBox(width: InSpacing.lg(context) - 4),
            SizedBox.square(
              dimension: height,
              child: widget.selected.isEmpty
                  ? Icon(
                      Icons.local_offer_outlined,
                      size: 18,
                      color: tokens.ink3,
                    )
                  : IconButton(
                      key: const Key('picker_tags_clear'),
                      icon: const Icon(Icons.close, size: 18),
                      tooltip: context.tr('clear_filter'),
                      padding: EdgeInsets.zero,
                      constraints: BoxConstraints.tight(Size.square(height)),
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: widget.onClear,
                    ),
            ),
            Expanded(
              child: Semantics(
                container: true,
                explicitChildNodes: true,
                label: context.tr('tags'),
                child: ScrollEdgeFades(
                  color: widget.color,
                  child: Listener(
                    onPointerSignal: _onPointerSignal,
                    child: ListView.separated(
                      key: const Key('picker_tags'),
                      controller: _scroll,
                      scrollDirection: Axis.horizontal,
                      addAutomaticKeepAlives: false,
                      padding: EdgeInsetsDirectional.only(
                        start: 4,
                        end: InSpacing.lg(context),
                      ),
                      itemCount: widget.tags.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (context, i) {
                        final tag = widget.tags[i];
                        return _TagChoice(
                          key: ValueKey('picker_tag_${tag.id}'),
                          tag: tag,
                          selected: widget.selected.contains(tag.id),
                          onTap: () => widget.onToggle(tag.id),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TagChoice extends StatelessWidget {
  const _TagChoice({
    super.key,
    required this.tag,
    required this.selected,
    required this.onTap,
  });

  final Tag tag;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final radius = BorderRadius.circular(InRadii.r2);
    return Semantics(
      button: true,
      selected: selected,
      label: tag.name,
      excludeSemantics: true,
      onTap: onTap,
      // The whole height takes the tap; the chip is drawn a little shorter.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: Env.isTouchPrimary ? 5 : 4),
          child: Material(
            color: selected ? tokens.accentSoft : Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: radius,
              side: BorderSide(color: selected ? tokens.accent : tokens.border),
            ),
            child: InkWell(
              borderRadius: radius,
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 8, end: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // One width for both marks, so a tap moves nothing.
                    SizedBox(
                      width: 14,
                      child: Center(
                        child: selected
                            ? Icon(
                                Icons.check,
                                size: 14,
                                color: tokens.accentInk,
                              )
                            : Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: parseTagColor(
                                    tag.color,
                                    fallback: tokens.ink3,
                                  ),
                                  shape: BoxShape.circle,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: Text(
                        tag.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: selected ? tokens.accentInk : tokens.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
