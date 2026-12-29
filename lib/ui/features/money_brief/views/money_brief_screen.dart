import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/semantics.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/docs_links.dart';
import 'package:admin/app/money_brief_scheduler.dart';
import 'package:admin/app/router.dart' show defaultPostLoginRoute;
import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/payment_types.dart' show paymentTypeLabel;
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/utils/haptics.dart';
import 'package:admin/ui/core/widgets/app_selection_area.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/core/widgets/link_text.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/help/open_help.dart';
import 'package:admin/ui/features/money_brief/brief_acts.dart';
import 'package:admin/ui/features/money_brief/brief_words.dart';
import 'package:admin/ui/features/money_brief/view_models/money_brief_view_model.dart';
import 'package:admin/ui/features/money_brief/widgets/brief_lead_card.dart';
import 'package:admin/ui/features/money_brief/widgets/brief_parts.dart';
import 'package:admin/ui/features/settings/widgets/money_brief_section.dart'
    show turnOnMoneyBrief;
import 'package:admin/utils/formatting.dart';

/// Pane width from which the brief takes two columns.
const double kBriefTwoColumnWidth = 840;

/// The most the two columns together, and the one column, may take.
const double kBriefMaxWidth = 1120;
const double kBriefColumnMaxWidth = 640;

/// The daily money brief at `/brief` (docs/money-brief.md): who to remind
/// today, one client at a time, then the rest of what the day has.
class MoneyBriefScreen extends StatefulWidget {
  const MoneyBriefScreen({super.key});

  @override
  State<MoneyBriefScreen> createState() => _MoneyBriefScreenState();
}

class _MoneyBriefScreenState extends State<MoneyBriefScreen> {
  late final Services _services = context.read<Services>();
  late MoneyBriefViewModel _vm;
  late BriefActs _acts;
  late String _companyId;
  Formatter? _formatter;
  late final AppLifecycleListener _lifecycle;

  final FocusNode _headline = FocusNode(
    debugLabel: 'money brief headline',
    skipTraversal: true,
  );

  bool _onStage = false;
  bool _waitingOpen = false;

  /// The brief the morning message was last told of.
  MoneyBrief? _seen;

  @override
  void initState() {
    super.initState();
    _companyId = _services.auth.session.value?.currentCompanyId ?? '';
    _open();
    _services.auth.session.addListener(_onSession);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (_onStage) unawaited(_vm.show());
      },
    );
  }

  void _open() {
    _vm = MoneyBriefViewModel(controller: _services.moneyBrief)
      ..addListener(_onVm)
      ..onHandedOver = _onHandedOver;
    _acts = BriefActs(context, _services, _vm);
    final id = _companyId;
    if (id.isEmpty) return;
    _services.formatterFor(id).then((f) {
      if (mounted && id == _companyId) setState(() => _formatter = f);
    });
  }

  void _onSession() {
    final id = _services.auth.session.value?.currentCompanyId ?? '';
    if (id == _companyId) return;
    final old = _vm;
    setState(() {
      _companyId = id;
      _formatter = null;
      _seen = null;
      _waitingOpen = false;
      _open();
    });
    old.dispose();
    if (_onStage && id.isNotEmpty) unawaited(_vm.show());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Mounted behind every other tab: opened, and come back to, is when it
    // is in front.
    final onStage = TickerMode.valuesOf(context).enabled;
    if (onStage == _onStage) return;
    _onStage = onStage;
    _vm.onStage(onStage);
    if (onStage && _companyId.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_vm.show());
      });
    }
  }

  @override
  void dispose() {
    _services.auth.session.removeListener(_onSession);
    _lifecycle.dispose();
    _headline.dispose();
    _vm.dispose();
    super.dispose();
  }

  BriefHandover? _wasHandover;

  void _onVm() {
    if (!mounted) return;
    final brief = _vm.brief;
    if (_onStage && brief != null && !identical(brief, _seen)) {
      final before = _seen?.newsKeys;
      _seen = brief;
      // Only with something it hasn't been told: each write plans anew.
      if (before == null || brief.newsKeys.difference(before).isNotEmpty) {
        unawaited(_services.moneyBrief.seen(brief));
      }
    }
    if (_vm.handover != _wasHandover) {
      _wasHandover = _vm.handover;
      if (_wasHandover == BriefHandover.reminded) {
        unawaited(InHaptics.light());
      }
    }
  }

  /// The next client is up: said aloud, and the focus goes to the headline,
  /// not to a button that is now about someone else.
  void _onHandedOver() {
    final done = _vm.done;
    if (!mounted || done == null) return;
    final words = _words;
    final left = _vm.lead == null
        ? words.tr('brief_all_done')
        : words.toRemind(_vm.left);
    _headline.requestFocus();
    SemanticsService.sendAnnouncement(
      View.of(context),
      '${_doneText(words, done)}. $left.',
      Directionality.of(context),
    );
  }

  String _doneText(BriefWords words, ({String name, bool queued}) done) =>
      done.queued
      ? words.tr('brief_waiting_to_send')
      : words.tr('brief_client_reminded', {'client': done.name});

  BriefWords get _words =>
      BriefWords(context, _formatter, _vm.brief?.day ?? Date.today());

  /// Asked for by the user, who is told when it doesn't get through.
  Future<void> _refresh() async {
    await _vm.refresh();
    if (mounted && _vm.failed && !_vm.nothingYet) {
      Notify.warning(context, context.tr('refresh_failed'));
    }
  }

  void _back() {
    final session = _services.auth.session.value;
    context.go(defaultPostLoginRoute(session));
  }

  @override
  Widget build(BuildContext context) {
    final globalNav = Breakpoints.isGlobalNavVisible(context);
    return ListenableBuilder(
      listenable: Listenable.merge([
        _vm,
        _services.phoneActions,
        _services.moneyBrief.choices,
        _services.moneyBrief.offerHidden,
      ]),
      builder: (context, _) {
        final tokens = context.inTheme;
        return Scaffold(
          backgroundColor: tokens.bg,
          appBar: globalNav
              ? null
              : AppBar(
                  leading: BackButton(onPressed: _back),
                  titleSpacing: 0,
                  title: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(context.tr('money_brief')),
                      _updated(context),
                    ],
                  ),
                  actions: [if (isNewGuideOn) const HelpButton()],
                ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (globalNav) _band(context),
              Expanded(
                child: Listener(
                  onPointerDown: (_) => _vm.touch(down: true),
                  onPointerUp: (_) => _vm.touch(down: false),
                  onPointerCancel: (_) => _vm.touch(down: false),
                  child: LayoutBuilder(
                    builder: (context, box) => _body(context, box),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// "Updated 7:58 AM", and whose brief it is when there are several.
  Widget _updated(BuildContext context) {
    final at = _vm.brief?.asOf;
    final session = _services.auth.session.value;
    final company = (session?.companies.length ?? 0) > 1
        ? session?.currentCompany?.displayName ?? ''
        : '';
    final when = _vm.refreshing && (at == null || !_isToday(at))
        ? context.tr('brief_updating')
        : at == null || _formatter == null
        ? ''
        : context.tr('updated_short', {'date': _words.moment(at)});
    final text = [company, when].where((s) => s.isNotEmpty).join(' · ');
    if (text.isEmpty) return const SizedBox.shrink();
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: context.inTheme.ink3,
      ),
    );
  }

  bool _isToday(DateTime at) {
    final t = at.toLocal();
    return Date(t.year, t.month, t.day) == Date.today();
  }

  Widget _band(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      constraints: const BoxConstraints(minHeight: InSizes.headerBand),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border(bottom: BorderSide(color: tokens.border)),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: InSpacing.lg(context),
        vertical: InSpacing.md(context),
      ),
      child: Row(
        children: [
          BackButton(onPressed: _back),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Flexible(
                  child: Text(
                    context.tr('money_brief'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: tokens.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Flexible(child: _updated(context)),
              ],
            ),
          ),
          IconButton(
            key: const ValueKey('brief_refresh'),
            tooltip: context.tr('refresh'),
            icon: const Icon(Icons.refresh, size: 20),
            onPressed: _vm.refreshing ? null : () => unawaited(_refresh()),
          ),
          if (isNewGuideOn) const HelpButton(),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, BoxConstraints box) {
    final brief = _vm.brief;
    if (brief == null || _formatter == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final wide = box.maxWidth >= kBriefTwoColumnWidth;
    final cap = wide ? kBriefMaxWidth : kBriefColumnMaxWidth;
    final inset = wide ? 20.0 : 12.0;
    final side = math.max(inset, (box.maxWidth - cap) / 2);
    return AppSelectionArea(
      child: RefreshIndicator(
        onRefresh: _refresh,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            // rtl: physical both sides take the same inset
            side,
            wide ? 20 : 12,
            side,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          child: _vm.nothingYet
              ? _notYet(context, box)
              : _content(
                  context,
                  brief,
                  wide: wide,
                  width: box.maxWidth - 2 * side,
                ),
        ),
      ),
    );
  }

  Widget _notYet(BuildContext context, BoxConstraints box) {
    if (_vm.refreshing) {
      return const Padding(
        padding: EdgeInsets.only(top: 80),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 64),
      child: Center(
        child: EmptyStateBody(
          icon: Icons.cloud_off_outlined,
          title: context.tr('brief_not_loaded'),
          action: FilledButton.tonal(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
            onPressed: () => unawaited(_vm.refresh()),
            child: Text(context.tr('retry')),
          ),
        ),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    MoneyBrief b, {
    required bool wide,
    required double width,
  }) {
    final words = _words;
    final lead = _vm.lead;
    final gap = wide ? 16.0 : 12.0;
    final today = _alsoToday(context, words, b, wide: wide);
    final due = _due(context, words, b);
    final columns = wide && (today != null || due != null);
    final top = [
      if (lead != null)
        _lead(
          context,
          words,
          lead,
          wide: wide,
          width: columns ? (width - gap) * 125 / 225 : width,
        ),
      ?_alsoLate(context, words, wide: wide),
    ];
    // On a quiet morning only: after the reminders, the end says enough.
    final received = lead == null && _vm.remindedToday + _vm.queued == 0
        ? _received(context, words, b)
        : null;
    final waiting = _waiting(context, words, b);
    final offer = _offer(context);
    Widget column(List<Widget> cards) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, card) in cards.indexed) ...[
          if (i > 0) SizedBox(height: gap),
          card,
        ],
      ],
    );
    final head = _head(context, words, b, wide: wide);
    if (wide) {
      final start = [...top, ?received, ?waiting];
      final end = [?today, ?due];
      if (start.isNotEmpty && end.isNotEmpty) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            head,
            const SizedBox(height: 18),
            _Columns(start: start, end: end, gap: gap),
            if (offer != null) ...[SizedBox(height: gap), offer],
          ],
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head,
        SizedBox(height: gap),
        column([...top, ?received, ?today, ?due, ?waiting, ?offer]),
      ],
    );
  }

  // The head -----------------------------------------------------------------

  Widget _head(
    BuildContext context,
    BriefWords words,
    MoneyBrief b, {
    required bool wide,
  }) {
    if (_vm.lead == null) return _end(context, words, b);
    final tokens = context.inTheme;
    final done = _vm.done;
    final late = b.lateInAll == null ? '' : words.moneyIn(b.lateInAll!);
    final received = b.recorded.total == null
        ? ''
        : words.moneyIn(b.recorded.total!);
    final size = wide ? 15.0 : 14.0;
    final lines = <Widget>[
      if (done != null)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              done.queued
                  ? Icons.schedule_send_outlined
                  : Icons.check_circle_outline,
              size: 17,
              color: done.queued ? tokens.warningInk : tokens.paidInk,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                _doneText(words, done),
                style: TextStyle(
                  fontSize: size,
                  fontWeight: FontWeight.w600,
                  color: done.queued ? tokens.warningInk : tokens.paidInk,
                ),
              ),
            ),
          ],
        )
      else ...[
        if (late.isNotEmpty)
          _maybeLink(
            context,
            words.tr('brief_late_in_all', {'amount': late}),
            TextStyle(fontSize: size, color: tokens.ink2),
            b.lateInAllLinks ? _acts.pastDue : null,
          ),
        if (received.isNotEmpty && b.recorded.rows.isNotEmpty)
          _maybeLink(
            context,
            words.tr('brief_received_since', {
              'amount': received,
              'day': words.day(b.recordedFrom),
            }),
            TextStyle(
              fontSize: size,
              fontWeight: FontWeight.w600,
              color: tokens.paidInk,
            ),
            () => context.go('/payments'),
          ),
      ],
      if (b.remind.known == BriefKnown.partial)
        Text(
          words.tr('brief_partial'),
          style: TextStyle(fontSize: 13, color: tokens.ink3),
        ),
    ];
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(14, wide ? 0 : 8, 14, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Focus(
            focusNode: _headline,
            child: Semantics(
              header: true,
              headingLevel: 1,
              child: Text(
                words.headline(b, _vm.left),
                style: TextStyle(
                  fontSize: wide ? 28 : 22,
                  height: 1.22,
                  fontWeight: FontWeight.w600,
                  color: tokens.ink,
                ),
              ),
            ),
          ),
          if (lines.isNotEmpty) const SizedBox(height: 6),
          if (wide && done == null && lines.length > 1)
            Wrap(
              children: [
                for (final (i, line) in lines.indexed) ...[
                  if (i > 0)
                    Text(
                      ' · ',
                      style: TextStyle(fontSize: size, color: tokens.ink2),
                    ),
                  line,
                ],
              ],
            )
          else
            ...lines,
        ],
      ),
    );
  }

  Widget _maybeLink(
    BuildContext context,
    String text,
    TextStyle style,
    VoidCallback? onTap,
  ) => onTap == null
      ? Text(text, style: style)
      : LinkText(label: text, onTap: onTap, color: style.color, style: style);

  /// No one left: the list has an end, and says so.
  Widget _end(BuildContext context, BriefWords words, MoneyBrief b) {
    final tokens = context.inTheme;
    final known = b.isQuiet;
    final reminded = _vm.remindedToday;
    final queued = _vm.queued;
    final didAny = reminded + queued > 0;
    final next = b.due.rows.isNotEmpty ? b.due.rows.first : b.nextDue;
    final lines = [
      if (reminded > 0) words.count('brief_all_reminded', reminded),
      if (queued > 0) words.count('brief_all_queued', queued),
      if (!didAny &&
          known &&
          next != null &&
          words.money(next.amount, next.currencyId).isNotEmpty)
        words.tr('brief_next_due', {
          'client': next.clientName,
          'amount': words.money(next.amount, next.currencyId),
          'when': words.day(next.dueOn, bare: false),
        }),
      if (!known) words.tr('brief_partial'),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 40, 20, 24),
      child: Column(
        children: [
          ExcludeSemantics(
            child: Image.asset('assets/images/icon.png', width: 60, height: 60),
          ),
          const SizedBox(height: 12),
          Focus(
            focusNode: _headline,
            child: Semantics(
              header: true,
              headingLevel: 1,
              child: Text(
                words.tr(didAny ? 'brief_all_done' : 'brief_no_one'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 22,
                  height: 1.22,
                  fontWeight: FontWeight.w600,
                  color: tokens.ink,
                ),
              ),
            ),
          ),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                line,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: tokens.ink2),
              ),
            ),
        ],
      ),
    );
  }

  // The client to start with, and the others ----------------------------------

  bool _callsFirst(BriefClientRow r) =>
      r.callFirst && _acts.phones(r).isNotEmpty;

  BriefMenuItem? _remindItem(BriefWords words, BriefClientRow r) =>
      !_acts.mayRemind(r) || r.send == BriefSend.queued
      ? null
      : (
          label: words.tr('brief_review_reminder'),
          icon: Icons.mail_outline,
          onTap: () => unawaited(_acts.remind(r)),
        );

  BriefMenuItem? _payItem(BriefWords words, BriefClientRow r) =>
      !_acts.mayEnterPayment
      ? null
      : (
          label: words.tr('enter_payment'),
          icon: Icons.payments_outlined,
          onTap: () => unawaited(_acts.enterPayment(r)),
        );

  BriefMenuItem? _callItem(BriefWords words, BriefClientRow r) =>
      _acts.phones(r).isEmpty
      ? null
      : (
          label: words.tr('call'),
          icon: Icons.call_outlined,
          onTap: () => unawaited(_acts.call(r)),
        );

  BriefMenuItem? _clientItem(BriefWords words, String clientId) =>
      clientId.isEmpty || !_acts.mayViewClients
      ? null
      : (
          label: words.tr('view_client'),
          icon: Icons.person_outline,
          onTap: () => _acts.viewClient(clientId),
        );

  BriefMenuItem? _snoozeItem(BriefWords words, BriefClientRow r) =>
      r.clientId.isEmpty
      ? null
      : r.waiting == BriefWaitReason.snoozed
      ? (
          label: words.tr('brief_end_snooze'),
          icon: Icons.snooze,
          onTap: () => unawaited(_vm.snooze(r, null)),
        )
      : (
          label: words.tr('snooze'),
          icon: Icons.snooze,
          onTap: () => unawaited(_acts.snooze(r, dayText: (d) => words.day(d))),
        );

  Widget _lead(
    BuildContext context,
    BriefWords words,
    BriefClientRow r, {
    required bool wide,
    required double width,
  }) {
    final remind = _remindItem(words, r);
    final pay = _payItem(words, r);
    final call = _callItem(words, r);
    final note = words.review(r);
    final review = note == null || !_acts.mayViewClients || r.clientId.isEmpty
        ? null
        : (
            label: words.tr('review'),
            icon: Icons.person_outline,
            onTap: () => _acts.viewClient(r.clientId),
          );
    final primary = review ?? (_callsFirst(r) ? call : remind ?? call);
    final secondary = pay;
    final card = BriefLeadCard(
      key: ValueKey('brief_lead_${r.clientId}'),
      row: r,
      words: words,
      width: width,
      wide: wide,
      primary: primary,
      secondary: secondary,
      note: note,
      stale: _vm.brief?.asOf == null || !_isToday(_vm.brief!.asOf!),
      handover: _vm.handover,
      menu: [
        for (final item in [
          remind,
          _snoozeItem(words, r),
          call,
          _clientItem(words, r.clientId),
        ])
          if (item != null && item.label != primary?.label) item,
      ],
      onMenu: (open) => _vm.touch(down: open),
      onOpen: () => _acts.open(r),
      onOutbox: _acts.outbox,
    );
    final motion = InMotion.of(context);
    return AnimatedSwitcher(
      duration: motion(InMotion.base),
      switchInCurve: InMotion.out,
      switchOutCurve: InMotion.in_,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, 0.12),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      layoutBuilder: (current, previous) => Stack(
        alignment: AlignmentDirectional.topStart,
        children: [
          for (final p in previous) Positioned.fill(child: _Clipped(child: p)),
          ?current,
        ],
      ),
      child: card,
    );
  }

  Widget? _alsoLate(
    BuildContext context,
    BriefWords words, {
    required bool wide,
  }) {
    final rest = _vm.rows.skip(1).toList();
    if (rest.isEmpty) return null;
    return BriefCard(
      title: words.tr('brief_also_late'),
      count: rest.length,
      children: [
        for (final r in rest.take(4)) _lateRow(context, words, r, wide: wide),
        if (rest.length > 4)
          BriefFooterLink(label: words.tr('view_all'), onTap: _acts.pastDue),
      ],
    );
  }

  Widget _lateRow(
    BuildContext context,
    BriefWords words,
    BriefClientRow r, {
    required bool wide,
  }) {
    final remind = _remindItem(words, r);
    final note = words.review(r);
    return BriefRow(
      key: ValueKey('brief_late_${r.clientId}'),
      name: r.clientName,
      amount: words.money(r.amount, r.currencyId),
      detail: TextSpan(
        text: [
          if (r.invoices.length == 1) ...[
            words.invoices(r),
            words.late(r.daysLate),
          ] else ...[
            words.invoices(r),
            words.tr('brief_oldest', {'late': words.late(r.daysLate)}),
          ],
          if (r.send == BriefSend.notSent)
            words.tr('brief_not_sent')
          else if (r.fact == BriefFact.emailBounced)
            words.fact(r),
          ?note,
        ].join(' · '),
      ),
      onTap: () => _acts.open(r),
      quick: wide && note == null ? remind : null,
      onMenu: (open) => _vm.touch(down: open),
      menu: [
        ?remind,
        ?_payItem(words, r),
        ?_snoozeItem(words, r),
        ?_callItem(words, r),
        ?_clientItem(words, r.clientId),
      ],
    );
  }

  // The rest of the day -------------------------------------------------------

  Widget? _alsoToday(
    BuildContext context,
    BriefWords words,
    MoneyBrief b, {
    required bool wide,
  }) {
    if (b.quotes.rows.isEmpty && b.ready.rows.isEmpty) return null;
    final warn = TextStyle(
      color: context.inTheme.warningInk,
      fontWeight: FontWeight.w600,
    );
    return BriefCard(
      title: words.tr('brief_also_today'),
      children: [
        for (final q in b.quotes.shown)
          () {
            final remind = _acts.mayRemindQuote(q) && q.send != BriefSend.queued
                ? (
                    label: words.tr('brief_review_reminder'),
                    icon: Icons.mail_outline,
                    onTap: () => unawaited(_acts.remindQuote(q)),
                  )
                : null;
            return BriefRow(
              key: ValueKey('brief_quote_${q.quoteId}'),
              name: q.clientName,
              amount: words.money(q.amount, q.currencyId),
              detail: TextSpan(
                children: [
                  TextSpan(text: '${words.tr('quote')} ${q.number} · '),
                  TextSpan(text: words.expires(q), style: warn),
                  if (q.send == BriefSend.queued)
                    TextSpan(text: ' · ${words.tr('brief_waiting_to_send')}')
                  else if (q.lastReminder case final on?)
                    TextSpan(
                      text:
                          ' · ${words.tr('brief_reminded_day', {'day': words.day(on)})}',
                    ),
                ],
              ),
              onTap: () => _acts.viewQuote(q.quoteId),
              quick: wide ? remind : null,
              onMenu: (open) => _vm.touch(down: open),
              menu: [
                ?remind,
                (
                  label: words.tr('view_quote'),
                  icon: Icons.request_quote_outlined,
                  onTap: () => _acts.viewQuote(q.quoteId),
                ),
                ?_clientItem(words, q.clientId),
              ],
            );
          }(),
        if (b.quotes.hasMore)
          BriefFooterLink(label: words.tr('view_all'), onTap: _acts.quotes),
        for (final r in b.ready.shown)
          BriefRow(
            key: ValueKey('brief_ready_${r.clientId}'),
            name: r.clientName,
            amount: r.money == null
                ? ''
                : words.money(r.money!.amount, r.money!.currencyId),
            detail: TextSpan(text: words.ready(r)),
            onTap: _acts.openReady(r),
            onMenu: (open) => _vm.touch(down: open),
            menu: [?_clientItem(words, r.clientId)],
          ),
      ],
    );
  }

  Widget? _due(BuildContext context, BriefWords words, MoneyBrief b) {
    if (b.due.rows.isEmpty) return null;
    final total = b.due.total;
    return BriefCard(
      title: words.tr('brief_due_week'),
      total: total == null ? null : words.money(total.amount, total.currencyId),
      fills: true,
      children: [
        for (final d in b.due.shown)
          BriefRow(
            name: d.clientName,
            leading: _DayTile(day: d.dueOn, formatter: _formatter!),
            detail: TextSpan(
              text: [
                d.number,
                if (d.isDeposit) words.tr('deposit'),
                if (d.autoBill) words.tr('auto_bill'),
              ].where((s) => s.isNotEmpty).join(' · '),
            ),
            amount: words.money(d.amount, d.currencyId),
            onTap: () => _acts.viewInvoice(d.invoiceId),
          ),
        if (b.due.hasMore)
          BriefFooterLink(label: words.tr('view_all'), onTap: _acts.due),
      ],
    );
  }

  Widget? _received(BuildContext context, BriefWords words, MoneyBrief b) {
    if (b.recorded.rows.isEmpty) return null;
    final total = b.recorded.total;
    return BriefCard(
      title: words.tr('brief_received_title', {
        'day': words.day(b.recordedFrom),
      }),
      total: total == null ? null : words.money(total.amount, total.currencyId),
      totalColor: context.inTheme.paidInk,
      children: [
        for (final p in b.recorded.shown)
          BriefRow(
            name: p.clientName,
            detail: TextSpan(
              text: [
                ownCapital(words.day(p.date)),
                if (p.typeId.isNotEmpty)
                  paymentTypeLabel(
                    Localization.of(context),
                    p.typeId,
                    _services.statics.paymentType(p.typeId)?.name ?? '',
                  ),
              ].where((s) => s.isNotEmpty).join(' · '),
            ),
            amount: words.money(p.amount, p.currencyId),
            onTap: () => _acts.viewPayment(p.paymentId),
          ),
        if (b.recorded.hasMore)
          BriefFooterLink(
            label: words.tr('view_all'),
            onTap: () => context.go('/payments'),
          ),
      ],
    );
  }

  Widget? _waiting(BuildContext context, BriefWords words, MoneyBrief b) {
    final rows = [
      for (final r in b.waiting)
        if (_vm.handover == null || r.clientId != _vm.lead?.clientId) r,
    ];
    if (rows.isEmpty) return null;
    final tokens = context.inTheme;
    return BriefSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _waitingOpen,
            child: InkWell(
              key: const ValueKey('brief_waiting'),
              onTap: () => setState(() => _waitingOpen = !_waitingOpen),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: InSizes.touchTarget),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: briefPad(context),
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: BriefHeading(words.tr('brief_waiting')),
                            ),
                            const SizedBox(width: 8),
                            BriefCount(rows.length),
                          ],
                        ),
                      ),
                      Icon(
                        _waitingOpen ? Icons.expand_less : Icons.expand_more,
                        size: 20,
                        color: tokens.ink3,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_waitingOpen)
            for (final r in rows) ...[
              Divider(height: 1, thickness: 1, color: tokens.border),
              BriefRow(
                key: ValueKey('brief_waiting_${r.clientId}'),
                name: r.clientName,
                amount: words.money(r.amount, r.currencyId),
                detail: TextSpan(text: words.waiting(r)),
                onTap: r.waiting == BriefWaitReason.queued
                    ? _acts.outbox
                    : () => _acts.open(r),
                onMenu: (open) => _vm.touch(down: open),
                menu: [
                  ?_remindItem(words, r),
                  ?_payItem(words, r),
                  ?_snoozeItem(words, r),
                  ?_callItem(words, r),
                  ?_clientItem(words, r.clientId),
                ],
              ),
            ],
        ],
      ),
    );
  }

  /// "Get this in the morning?", until answered.
  Widget? _offer(BuildContext context) {
    final c = _services.moneyBrief;
    if (!MoneyBriefScheduler.offered ||
        c.prefs.on ||
        c.offerHidden.value ||
        // Nothing would ever come: it asks for reminders they can't send.
        !(_vm.brief?.mayRemind ?? false)) {
      return null;
    }
    final tokens = context.inTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 14),
      child: Row(
        children: [
          Expanded(
            child: Text(
              context.tr('brief_offer'),
              style: TextStyle(fontSize: 13, color: tokens.ink2),
            ),
          ),
          TextButton(
            key: const ValueKey('brief_turn_on'),
            style: TextButton.styleFrom(
              minimumSize: Size(64, kBriefTarget),
              foregroundColor: tokens.accentInk,
            ),
            onPressed: () => unawaited(turnOnMoneyBrief(context)),
            child: Text(context.tr('brief_turn_on')),
          ),
          SizedBox.square(
            dimension: kBriefTarget,
            child: IconButton(
              key: const ValueKey('brief_offer_hide'),
              tooltip: context.tr('dismiss'),
              icon: const Icon(Icons.close, size: 18),
              color: tokens.ink3,
              padding: EdgeInsets.zero,
              style: const ButtonStyle(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => unawaited(c.offerHidden.set(true)),
            ),
          ),
        ],
      ),
    );
  }
}

/// [text] as the first word of its line.
String ownCapital(String text) => text.isEmpty
    ? text
    : text.substring(0, 1).toUpperCase() + text.substring(1);

/// The leaving card, kept inside the room of the one that replaces it.
class _Clipped extends StatelessWidget {
  const _Clipped({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: ClipRect(
        child: OverflowBox(
          alignment: AlignmentDirectional.topStart,
          minHeight: 0,
          maxHeight: double.infinity,
          child: child,
        ),
      ),
    ),
  );
}

/// Two columns that end level: the last card of the shorter one takes what is
/// left.
class _Columns extends StatelessWidget {
  const _Columns({required this.start, required this.end, required this.gap});

  final List<Widget> start;
  final List<Widget> end;
  final double gap;

  @override
  Widget build(BuildContext context) {
    Widget column(List<Widget> cards) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, card) in cards.indexed) ...[
          if (i > 0) SizedBox(height: gap),
          if (i == cards.length - 1) Expanded(child: card) else card,
        ],
      ],
    );
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(flex: 125, child: column(start)),
          SizedBox(width: gap),
          Expanded(flex: 100, child: column(end)),
        ],
      ),
    );
  }
}

/// `Wed` over `30`.
class _DayTile extends StatelessWidget {
  const _DayTile({required this.day, required this.formatter});

  final Date day;
  final Formatter formatter;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Semantics(
      label: formatter.dayWithWeekday(day),
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 40),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              formatter.weekdayShort(day),
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: tokens.ink3,
              ),
            ),
            Text(
              '${day.day}',
              style: TextStyle(
                fontSize: 15,
                height: 1.15,
                fontWeight: FontWeight.w600,
                color: tokens.ink2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
