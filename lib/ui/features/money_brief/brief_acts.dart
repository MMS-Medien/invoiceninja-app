import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/invoice.dart' show Invoice;
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/money_brief/money_brief_memory.dart';
import 'package:admin/domain/phone/phone_candidates.dart';
import 'package:admin/domain/quick_create.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/list/deep_link_filter_intent.dart';
import 'package:admin/ui/core/list/invoice_kpi_intents.dart'
    show kInvoiceDueDateColumnId;
import 'package:admin/ui/core/widgets/party_call_button.dart';
import 'package:admin/ui/features/dashboard/helpers/attention_acts.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_actions.dart';
import 'package:admin/ui/features/money_brief/view_models/money_brief_view_model.dart';

/// What can be done from the money brief, on the record as it is by then.
/// Nothing is sent from here: a reminder opens its email to check.
class BriefActs {
  BriefActs(this.context, this.services, this.vm);

  final BuildContext context;
  final Services services;
  final MoneyBriefViewModel vm;

  bool mayRemind(BriefClientRow r) =>
      (vm.brief?.mayRemind ?? false) &&
      _mayEdit(
        'invoice',
        r.toRemind.id,
        r.toRemind.userId,
        r.toRemind.assignedUserId,
      );

  bool mayRemindQuote(BriefQuoteRow q) =>
      (vm.brief?.mayRemind ?? false) &&
      _mayEdit('quote', q.quoteId, q.userId, q.assignedUserId);

  bool _mayEdit(String entity, String id, String by, String to) =>
      services.auth.session.value?.canEditRecord(
        entity,
        createdBy: by,
        assignedTo: to,
        recordId: id,
      ) ??
      false;

  bool _mayCreate(EntityType type) {
    final me = services.auth.session.value?.currentCompany;
    return quickCreateEntities(
      hasCreateRoute: (t) => services.entityRegistry[t]?.newRoute != null,
      moduleOn: (t) => me?.moduleEnabled(t) ?? false,
      can: (p) => me?.can(p) ?? false,
    ).contains(type);
  }

  bool get mayEnterPayment => _mayCreate(EntityType.payment);

  bool get mayViewClients =>
      services.auth.session.value?.currentCompany?.mayBrowse(
        EntityType.client,
      ) ??
      false;

  /// The client's numbers, where calling is switched on.
  List<PhoneCandidate> phones(BriefClientRow r) =>
      services.phoneActions.value.tapToCall ? r.phones : const [];

  Future<void> remind(BriefClientRow r) async {
    vm.startReminding(r);
    final went = await _onInvoice(r, InvoiceAction.sendEmail);
    if (!went) vm.stopReminding();
  }

  Future<void> enterPayment(BriefClientRow r) =>
      _onInvoice(r, InvoiceAction.enterPayment);

  Future<bool> _onInvoice(BriefClientRow r, InvoiceAction action) {
    final paid = context.tr('brief_has_paid', {'client': r.clientName});
    final gone = context.tr('no_longer_owed');
    return actOnAttentionInvoice(
      context,
      services,
      invoiceId: r.toRemind.id,
      clientId: r.clientId,
      action: action,
      template: r.toRemind.nextTemplate,
      from: 'brief',
      resolvedMessage: (Invoice? i) => paidMeanwhile(i) ? paid : gone,
      onResolved: (_) => unawaited(vm.refresh()),
    );
  }

  Future<void> remindQuote(BriefQuoteRow q) => remindAttentionQuote(
    context,
    services,
    quoteId: q.quoteId,
    clientId: q.clientId,
    from: 'brief',
    onResolved: () => unawaited(vm.refresh()),
  );

  Future<void> call(BriefClientRow r) => pickAndCallPhone(
    context,
    candidates: phones(r),
    partyName: r.clientName,
    clientId: r.clientId,
    onViewParty: mayViewClients ? () => viewClient(r.clientId) : null,
    logTarget: r.clientId.isEmpty
        ? null
        : (type: EntityType.client, id: r.clientId, subject: r.clientName),
    explicitAction: true,
  );

  void viewClient(String id) => context.go('/clients/$id?view=full');
  void viewInvoice(String id) => context.go('/invoices/$id?view=full');
  void viewQuote(String id) => context.go('/quotes/$id?view=full');
  void viewPayment(String id) => context.go('/payments/$id?view=full');

  /// The client where several are late and the user may see clients, their
  /// oldest invoice otherwise.
  void open(BriefClientRow r) =>
      r.invoices.length > 1 && r.clientId.isNotEmpty && mayViewClients
      ? viewClient(r.clientId)
      : viewInvoice(r.oldest.id);

  /// What a tap on [r] opens; null where that is a client the user may not see.
  VoidCallback? openReady(BriefReadyRow r) =>
      r.quoteIds.length == 1 && r.hours == null && r.expenseIds.isEmpty
      ? () => viewQuote(r.quoteIds.single)
      : mayViewClients && r.clientId.isNotEmpty
      ? () => viewClient(r.clientId)
      : null;

  void outbox() => context.go('/sync/outbox');

  /// The Past Due list: what "late in all" adds up.
  void pastDue() => context.go(
    '/invoices',
    extra: ListFilterIntent(
      extraFilters: const {
        'overdue': {'true'},
      },
      sortField: kInvoiceDueDateColumnId,
      sortAscending: true,
    ),
  );

  void due() {
    final b = vm.brief;
    if (b == null) return;
    context.go(
      '/invoices',
      extra: ListFilterIntent(
        extraFilters: {
          'status_id': const {'2', '3'},
          'due_date_range': {
            'due_date,${b.day.toIso()},${b.day.addDays(7).toIso()}',
          },
        },
        sortField: kInvoiceDueDateColumnId,
        sortAscending: true,
      ),
    );
  }

  void quotes() {
    final b = vm.brief;
    if (b == null) return;
    context.go(
      '/quotes',
      extra: ListFilterIntent(
        extraFilters: {
          'client_status': const {'sent'},
          'due_date_range': {
            'due_date,${b.day.toIso()},${b.day.addDays(7).toIso()}',
          },
        },
        sortField: kInvoiceDueDateColumnId,
        sortAscending: true,
      ),
    );
  }

  /// Asks for how long, then leaves the client alone until that day.
  Future<void> snooze(
    BriefClientRow r, {
    required String? Function(Date) dayText,
  }) async {
    final today = vm.controller.today;
    final until = await showDialog<Date>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (dialog) => SimpleDialog(
        title: Semantics(
          header: true,
          headingLevel: 1,
          child: Text(
            dialog.tr('brief_snooze_title', {'client': r.clientName}),
          ),
        ),
        children: [
          for (final days in BriefSnoozes.choices)
            _choice(
              dialog,
              dialog.tr(days == 7 ? 'brief_one_week' : 'brief_three_days'),
              dayText(today.addDays(days)),
              () => Navigator.of(dialog).pop(today.addDays(days)),
            ),
          _choice(dialog, dialog.tr('select_date'), null, () async {
            final first = today.addDays(1);
            final picked = await showDatePicker(
              context: dialog,
              anchorPoint: foldAnchorPoint(dialog),
              firstDate: DateTime(first.year, first.month, first.day),
              lastDate: DateTime(first.year + 1, first.month, first.day),
              initialDate: DateTime(first.year, first.month, first.day),
            );
            if (picked != null && dialog.mounted) {
              Navigator.of(
                dialog,
              ).pop(Date(picked.year, picked.month, picked.day));
            }
          }),
        ],
      ),
    );
    if (until != null) await vm.snooze(r, until);
  }

  Widget _choice(
    BuildContext context,
    String label,
    String? day,
    VoidCallback onTap,
  ) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
    title: Text(label),
    trailing: day == null ? null : Text(day),
    onTap: onTap,
  );
}
