import 'package:decimal/decimal.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/detail/entity_quick_actions.dart'
    show findActionItem;
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/dashboard/helpers/attention_record_verdict.dart';
import 'package:admin/ui/features/dashboard/helpers/needs_attention.dart';
import 'package:admin/ui/features/invoices/widgets/invoice_actions.dart';
import 'package:admin/ui/features/quotes/widgets/quote_actions.dart';

/// Runs [action] on an invoice a list named — on the invoice **as it is
/// now**, not as the list last had it: the needs-attention band's and the
/// money brief's.
///
/// The row is the server's past-due list, cached, while every action screen
/// reads the local database — and the app loads invoices a page at a time, so
/// an old overdue invoice is exactly the one that may never have been
/// browsed to. Acting on the row meant a Send Email screen reading "No
/// records found" and a payment form with a blank invoice. And between that
/// fetch and this tap the invoice may have been paid. So: fetch it, look at
/// it, then act or say why not.
///
/// True once it went on to the action. [onResolved] is told of an invoice no
/// longer owed; [resolvedMessage] is what the user reads of it. [from] marks
/// the page to come back to after the email (`brief`).
Future<bool> actOnAttentionInvoice(
  BuildContext context,
  Services services, {
  required String invoiceId,
  required String clientId,
  required InvoiceAction action,
  required String template,
  void Function(Invoice? invoice)? onResolved,
  String Function(Invoice? invoice)? resolvedMessage,
  String? from,
}) async {
  if (!await services.unsavedChangesGuard.confirmIfDirty(context)) return false;
  final companyId = services.auth.session.value?.currentCompanyId ?? '';
  await _fetch(services, companyId, clientId, () {
    return services.invoices.refreshByIds(
      companyId: companyId,
      ids: [invoiceId],
    );
  });
  final invoice = await services.invoices
      .watch(companyId: companyId, id: invoiceId)
      .first;
  if (!context.mounted ||
      companyId != services.auth.session.value?.currentCompanyId) {
    return false;
  }
  switch (invoiceVerdict(invoice)) {
    case AttentionVerdict.unavailable:
      Notify.warning(context, context.tr('connect_to_load_record'));
      return false;
    case AttentionVerdict.resolved:
      Notify.info(
        context,
        resolvedMessage?.call(invoice) ?? context.tr('no_longer_owed'),
      );
      onResolved?.call(invoice);
      return false;
    case AttentionVerdict.act:
      break;
  }
  final item = findActionItem<InvoiceAction>(
    InvoiceActions.itemsFor(context, invoice!, (_) {}),
    action,
  );
  if (item == null || !item.enabled) {
    Notify.warning(context, context.tr('action_not_available'));
    return false;
  }
  if (action == InvoiceAction.sendEmail) {
    // Open on the reminder, not on the "here is your invoice" email the
    // composer otherwise starts with.
    context.go(
      '/invoices/${invoice.id}/email?view=full&template=$template${_from(from)}',
    );
    return true;
  }
  await InvoiceActions.dispatch(context, services, companyId, invoice, action);
  return true;
}

/// A reminder for a quote about to lapse — see [actOnAttentionInvoice].
Future<bool> remindAttentionQuote(
  BuildContext context,
  Services services, {
  required String quoteId,
  required String clientId,
  VoidCallback? onResolved,
  String? from,
}) async {
  if (!await services.unsavedChangesGuard.confirmIfDirty(context)) return false;
  final companyId = services.auth.session.value?.currentCompanyId ?? '';
  await _fetch(services, companyId, clientId, () {
    return services.quotes.refreshByIds(companyId: companyId, ids: [quoteId]);
  });
  final quote = await services.quotes
      .watch(companyId: companyId, id: quoteId)
      .first;
  if (!context.mounted ||
      companyId != services.auth.session.value?.currentCompanyId) {
    return false;
  }
  switch (quoteVerdict(quote)) {
    case AttentionVerdict.unavailable:
      Notify.warning(context, context.tr('connect_to_load_record'));
      return false;
    case AttentionVerdict.resolved:
      Notify.info(context, context.tr('no_longer_open_quote'));
      onResolved?.call();
      return false;
    case AttentionVerdict.act:
      break;
  }
  final item = findActionItem<QuoteAction>(
    QuoteActions.itemsFor(context, quote!, (_) {}),
    QuoteAction.sendEmail,
  );
  if (item == null || !item.enabled) {
    Notify.warning(context, context.tr('action_not_available'));
    return false;
  }
  context.go(
    '/quotes/${quote.id}/email?view=full&template=$kQuoteReminderTemplate'
    '${_from(from)}',
  );
  return true;
}

String _from(String? from) => from == null ? '' : '&from=$from';

/// Whether [invoice] is off the list because it was paid.
bool paidMeanwhile(Invoice? invoice) =>
    invoice != null && !invoice.isDeleted && invoice.balance <= Decimal.zero;

/// Both swallow a failed fetch and leave whatever is cached, which is what
/// makes the offline case fall through to the verdict.
Future<void> _fetch(
  Services services,
  String companyId,
  String clientId,
  Future<void> Function() record,
) async {
  try {
    await record();
    if (clientId.isNotEmpty) {
      await services.clients.ensureLoaded(companyId: companyId, id: clientId);
    }
  } catch (_) {
    // Decided by what is on the device.
  }
}
