import 'dart:async';
import 'dart:math' as math;

import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/company_gateway.dart';
import 'package:admin/domain/entity_state.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';
import 'package:admin/ui/core/widgets/status_pill.dart';
import 'package:admin/ui/features/gateways/gateway_order_writer.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/widgets/settings_scope_banner.dart';
import 'package:admin/ui/core/fold_geometry.dart';

final _log = Logger('GatewayReorderScreen');

/// Which of the company's gateways a client or group is offered, and in what
/// order. Company scope continues to use `CompanyGatewayListScreen`'s CRUD
/// list, where a gateway is turned off by archiving it.
///
/// What this screen owns:
///   * the scope banner (delegated to `SettingsScopeBanner`),
///   * a `ReorderableListView` with drag handles and Remove on every row,
///   * the gateways left out, below it, each with Add,
///   * debounced save through `writeGatewayOrder(...)`,
///   * the line that says whose gateways these are,
///   * a "Reset to default" AppBar action that clears the scope's override.
///
/// Reads are sourced from `services.companyGateways.watchPage(...)` with
/// `states: {EntityState.active}` so archived / deleted rows don't appear
/// in the reorder set.
class GatewayReorderScreen extends StatefulWidget {
  const GatewayReorderScreen({super.key});

  @override
  State<GatewayReorderScreen> createState() => _GatewayReorderScreenState();
}

class _GatewayReorderScreenState extends State<GatewayReorderScreen> {
  static const _kDebounce = Duration(milliseconds: 250);
  static const _kMaxWidth = 720.0;

  late final Services _services;

  /// The scope this screen was opened on, copied: a change made just before
  /// the scope is left still belongs to the client or group it was made for.
  final SettingsLevelController _scope = SettingsLevelController();
  late final String _companyId;

  /// Source-of-truth gateway rows from the repo. The reordered display
  /// list is materialized from this + `_resolution.csv` on each rebuild. Null
  /// until Drift first answers.
  List<CompanyGateway>? _gateways;

  /// The current scope's resolved order + override state, refreshed
  /// after each save. Null until it is first known: nothing is listed before
  /// then, or every gateway would show as offered for a moment, and a Remove
  /// tapped there would save the wrong list.
  GatewayOrderResolution? _resolution;

  /// The gateways offered after the user's latest change, in order, until it
  /// is saved. Empty means none. Cleared on save / reset.
  List<String>? _pendingOrder;

  StreamSubscription<List<CompanyGateway>>? _gatewaysSub;
  Timer? _saveDebounce;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _services = context.read<Services>();
    final scope = context.read<SettingsLevelController>();
    _scope.setLevel(
      scope.level,
      targetId: scope.targetId,
      targetName: scope.targetName,
    );
    _companyId = _services.auth.session.value!.currentCompanyId;
    _subscribeGateways();
    _resolveOrder();
  }

  void _subscribeGateways() {
    _gatewaysSub = _services.companyGateways
        .watchPage(
          companyId: _companyId,
          loadedPages: 1,
          states: const {EntityState.active},
        )
        .listen((rows) {
          if (!mounted) return;
          setState(() => _gateways = rows);
        });
  }

  Future<void> _resolveOrder() async {
    final next = await resolveGatewayOrder(_services, _scope);
    if (!mounted) return;
    setState(() => _resolution = next);
  }

  @override
  void dispose() {
    _gatewaysSub?.cancel();
    final pending = _pendingOrder;
    if ((_saveDebounce?.isActive ?? false) && pending != null) {
      // Leaving within the debounce: the change is still saved.
      unawaited(
        writeGatewayOrder(_services, _scope, gatewayIdsCsv(pending)).catchError(
          (Object e, StackTrace st) {
            _log.warning('gateway list not saved on leaving', e, st);
          },
        ),
      );
    }
    _saveDebounce?.cancel();
    super.dispose();
  }

  /// Build the displayed gateway sequence. Priority:
  ///   1. User's in-flight `_pendingOrder` from the latest change, if any.
  ///   2. The resolved scope-or-inherited CSV from `_resolution`.
  ///   3. Whatever Drift returned (already sorted by the list VM's default).
  ///
  /// Only the gateways the CSV names ([gatewaysInScopeOrder]): it is the
  /// scope's whitelist, and a change saves exactly what is shown here.
  List<CompanyGateway> get _orderedGateways {
    final gateways = _gateways;
    final resolution = _resolution;
    if (gateways == null || resolution == null) return const [];
    final pending = _pendingOrder;
    final csvSource = pending == null ? resolution.csv : gatewayIdsCsv(pending);
    return gatewaysInScopeOrder(gateways, csvSource);
  }

  void _onReorder(int oldIndex, int newIndex) {
    final ordered = _orderedGateways;
    if (ordered.isEmpty) return;
    final next = List<CompanyGateway>.from(ordered);
    final moved = next.removeAt(oldIndex);
    next.insert(newIndex, moved);
    _change(next);
  }

  void _remove(CompanyGateway gateway) => _change([
    for (final g in _orderedGateways)
      if (g.id != gateway.id) g,
  ]);

  void _add(CompanyGateway gateway) => _change([..._orderedGateways, gateway]);

  void _change(List<CompanyGateway> offered) {
    setState(() => _pendingOrder = [for (final g in offered) g.id]);
    _scheduleSave();
  }

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(_kDebounce, _commit);
  }

  Future<void> _commit() async {
    final pending = _pendingOrder;
    if (pending == null) return;
    setState(() => _saving = true);
    try {
      await writeGatewayOrder(_services, _scope, gatewayIdsCsv(pending));
      // Resolve again — the just-written value should now appear as the
      // active override, flipping `isOverriding` to true.
      await _resolveOrder();
      if (!mounted) return;
      Notify.success(context, context.tr('order_saved'));
    } catch (e) {
      if (mounted) Notify.error(context, e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          // Only clear the pending order if a NEWER drag didn't replace it
          // while the save was in flight — else that later reorder is silently
          // dropped and never saved.
          if (identical(_pendingOrder, pending)) _pendingOrder = null;
        });
      }
    }
  }

  Future<void> _onReset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('reset_gateway_order')),
        content: Text(
          ctx.tr('reset_gateway_order_confirm', {'name': _targetName(ctx)}),
        ),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(ctx.tr('cancel')),
          ),
          PrimaryDialogAction(
            label: ctx.tr('reset'),
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    // A change still waiting to be saved would put the list back.
    _saveDebounce?.cancel();
    setState(() {
      _pendingOrder = null;
      _saving = true;
    });
    try {
      await clearGatewayOrderOverride(_services, _scope);
      await _resolveOrder();
      if (!mounted) return;
      Notify.success(context, context.tr('order_saved'));
    } catch (e) {
      if (mounted) Notify.error(context, e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// The client or group this is about, by name.
  String _targetName(BuildContext context) {
    final name = _scope.targetName?.trim() ?? '';
    if (name.isNotEmpty) return name;
    return context.tr(_scope.isGroup ? 'group' : 'client');
  }

  @override
  Widget build(BuildContext context) {
    final gateways = _gateways;
    final resolution = _resolution;
    final ordered = _orderedGateways;
    final offeredIds = {for (final g in ordered) g.id};
    final notOffered = [
      for (final g in gateways ?? const <CompanyGateway>[])
        if (!offeredIds.contains(g.id)) g,
    ];
    final isOverriding = resolution?.isOverriding ?? false;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('gateway_display_order')),
        actions: [
          if (isOverriding)
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: _saving ? null : _onReset,
              // The short word: the full one leaves a phone no title.
              child: Text(context.tr('reset')),
            ),
          if (_saving)
            Padding(
              padding: EdgeInsetsDirectional.only(end: InSpacing.md(context)),
              child: const Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          const SettingsScopeBanner(),
          if (gateways == null || resolution == null)
            const Spacer()
          else if (gateways.isEmpty)
            const Expanded(child: _EmptyState())
          else ...[
            if (ordered.isEmpty)
              const _NoneOfferedStrip()
            else
              _SourceStrip(
                name: _targetName(context),
                isOwn: isOverriding || _pendingOrder != null,
                groupName: resolution.inheritedSourceLabel,
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => _list(
                  // The settings column's width, start-aligned; padding
                  // rather than a narrower list, so the pane still
                  // scrolls wherever the pointer is.
                  padding: EdgeInsetsDirectional.only(
                    top: InSpacing.sm,
                    bottom: InSpacing.xl,
                    end: math.max(0, constraints.maxWidth - _kMaxWidth),
                  ).resolve(Directionality.of(context)),
                  ordered: ordered,
                  notOffered: notOffered,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _list({
    required EdgeInsets padding,
    required List<CompanyGateway> ordered,
    required List<CompanyGateway> notOffered,
  }) {
    final rest = [
      if (notOffered.isNotEmpty) const _NotOfferedHeading(),
      for (final g in notOffered)
        _GatewayRow(
          key: ValueKey('not-offered-${g.id}'),
          gateway: g,
          onAdd: () => _add(g),
        ),
    ];
    if (ordered.isEmpty) {
      return ListView(
        addAutomaticKeepAlives: false,
        padding: padding,
        children: rest,
      );
    }
    return ReorderableListView.builder(
      padding: padding,
      buildDefaultDragHandles: false,
      itemCount: ordered.length,
      onReorderItem: _onReorder,
      footer: rest.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rest,
            ),
      itemBuilder: (context, i) {
        final g = ordered[i];
        return _GatewayRow(
          key: ValueKey(g.id),
          gateway: g,
          index: i,
          onRemove: () => _remove(g),
        );
      },
    );
  }
}

/// Whose gateways these are, by name: inherited, or this client's or group's
/// own list, which a gateway added to the company later does not join by
/// itself. The name says that Remove touches nobody else.
class _SourceStrip extends StatelessWidget {
  const _SourceStrip({
    required this.name,
    required this.isOwn,
    required this.groupName,
  });

  final String name;
  final bool isOwn;

  /// The group the list comes from; null when it is the company's.
  final String? groupName;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final group = groupName ?? '';
    return _Strip(
      icon: Icons.info_outline,
      iconColor: tokens.ink3,
      color: tokens.surfaceAlt,
      text: isOwn
          ? context.tr('gateway_order_own', {'name': name})
          : group.isNotEmpty
          ? context.tr('gateway_order_inherits_from_group_named', {
              'name': name,
              'group': group,
            })
          : context.tr('gateway_order_inherits_from_company', {'name': name}),
    );
  }
}

/// The company has gateways, but this scope offers none of them ('0', or only
/// ids no longer active), so its invoices can't be paid online
/// (`PaymentMethod::getGateways`). Add, just below, is the way back.
class _NoneOfferedStrip extends StatelessWidget {
  const _NoneOfferedStrip();

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return _Strip(
      icon: Icons.warning_amber_rounded,
      iconColor: tokens.warning,
      color: tokens.warningSoft,
      text: context.tr('no_gateways_offered_here_help'),
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip({
    required this.icon,
    required this.iconColor,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color iconColor;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: color,
      padding: EdgeInsets.symmetric(
        horizontal: InSpacing.lg(context),
        vertical: InSpacing.sm,
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: iconColor),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: context.inTheme.ink2, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _NotOfferedHeading extends StatelessWidget {
  const _NotOfferedHeading();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        InSpacing.lg(context),
        InSpacing.xl,
        InSpacing.lg(context),
        InSpacing.xs,
      ),
      child: Semantics(
        header: true,
        headingLevel: 2,
        child: Text(
          context.tr('gateways_not_offered_here'),
          style: TextStyle(
            color: context.inTheme.ink2,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

/// One gateway: offered (Remove and a drag handle) or not (Add).
class _GatewayRow extends StatelessWidget {
  const _GatewayRow({
    super.key,
    required this.gateway,
    this.index,
    this.onRemove,
    this.onAdd,
  });

  final CompanyGateway gateway;

  /// Its place among the offered ones; null for one that is not offered.
  final int? index;
  final VoidCallback? onRemove;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final services = context.read<Services>();
    final providerName = services.statics.gateway(gateway.gatewayKey)?.name;
    final display = gateway.resolveDisplayName(gatewayName: providerName);
    final index = this.index;
    final offered = index != null;
    final action = context.tr(offered ? 'remove' : 'add');
    return Container(
      decoration: BoxDecoration(
        border: BorderDirectional(bottom: BorderSide(color: tokens.border)),
      ),
      child: ListTile(
        contentPadding: EdgeInsetsDirectional.only(
          start: InSpacing.lg(context),
          end: InSpacing.sm,
        ),
        leading: Icon(
          Icons.account_balance_wallet_outlined,
          size: 22,
          color: offered ? null : tokens.ink3,
        ),
        title: Text(
          display,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: offered ? null : tokens.ink2,
          ),
        ),
        subtitle: providerName != null && providerName != display
            ? Text(providerName, maxLines: 1, overflow: TextOverflow.ellipsis)
            : null,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (gateway.testMode) ...[
              StatusPill(
                label: context.tr('test'),
                fgColor: tokens.sent,
                bgColor: tokens.sentSoft,
              ),
              const SizedBox(width: InSpacing.sm),
            ],
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(64, 44)),
              onPressed: offered ? onRemove : onAdd,
              child: Text(action, semanticsLabel: '$action $display'),
            ),
            if (index != null)
              ReorderableDragStartListener(
                index: index,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(Icons.drag_handle, color: tokens.ink3),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.account_balance_wallet_outlined,
      title: context.tr('no_company_gateways_yet'),
      subtitle: context.tr('no_gateways_for_reorder_subtitle'),
    );
  }
}
