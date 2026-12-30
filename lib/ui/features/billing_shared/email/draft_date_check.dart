import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/billing/draft_date.dart';
import 'package:admin/domain/billing/invoice_lock.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';

/// What the user chose about a draft's out-of-date dates.
enum DraftDateAnswer { useToday, sendAnyway }

/// Asks before a draft with out-of-date dates is emailed
/// (invoiceninja/app#282). [lines] say what is out of date; [canUseToday]
/// offers to date it today. Null is Cancel, which a dismiss is too.
Future<DraftDateAnswer?> showDraftDateDialog(
  BuildContext context, {
  required List<String> lines,
  required bool canUseToday,
}) => showDialog<DraftDateAnswer>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (ctx) {
    void answer(DraftDateAnswer a) => Navigator.of(ctx).pop(a);
    return AlertDialog(
      title: Text(ctx.tr('send_with_these_dates')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, line) in lines.indexed) ...[
            if (i > 0) SizedBox(height: InSpacing.sm),
            Text(line),
          ],
        ],
      ),
      // Three buttons stack on a phone.
      actionsOverflowButtonSpacing: InSpacing.sm,
      actions: [
        OutlinedButton(
          // The safe one, as in `showConfirmActionDialog`: the Enter that
          // pressed Send must not answer this too.
          autofocus: true,
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(ctx.tr('cancel')),
        ),
        if (canUseToday)
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () => answer(DraftDateAnswer.sendAnyway),
            child: Text(ctx.tr('send_anyway')),
          ),
        PrimaryDialogAction(
          label: ctx.tr(canUseToday ? 'use_todays_date' : 'send_anyway'),
          autofocus: false,
          showEnterHint: false,
          onPressed: () => answer(
            canUseToday ? DraftDateAnswer.useToday : DraftDateAnswer.sendAnyway,
          ),
        ),
      ],
    );
  },
);

/// One draft of a list's selection, as [DraftDatesBulkCheck] sees it.
abstract class DraftDatesSource<T> {
  const DraftDatesSource();

  /// Null when [doc] isn't a draft, or its dates are fine.
  DraftDateProblem? problemOf(T doc);

  /// Whether this user may date [doc] today.
  Future<bool> canUseToday(T doc);

  /// Dates [doc] today, as it is stored now.
  Future<void> useToday(T doc);
}

class InvoiceDraftDates extends DraftDatesSource<Invoice> {
  const InvoiceDraftDates(this.services, this.companyId);

  final Services services;
  final String companyId;

  @override
  DraftDateProblem? problemOf(Invoice doc) => !doc.isDraft
      ? null
      : draftDateProblem(
          Date.today(),
          date: doc.date,
          dueDate: doc.dueDate,
          partialDueDate: doc.partialDueDate,
        );

  /// The lock is asked of the date it has now: the server asks it of the date
  /// it stored, so an invoice locked at the end of its month is not let out by
  /// the new one.
  @override
  Future<bool> canUseToday(Invoice doc) async =>
      problemOf(doc)?.oldDate != null &&
      !doc.isDeleted &&
      _may(services, 'edit_invoice') &&
      await resolveInvoiceLockReason(
            settings: services.settings,
            companyId: companyId,
            invoice: doc,
          ) ==
          InvoiceLockReason.none;

  @override
  Future<void> useToday(Invoice doc) async {
    final now =
        await services.invoices.watch(companyId: companyId, id: doc.id).first ??
        doc;
    final dates = _datesOf(
      now.isDraft,
      now.date,
      now.dueDate,
      now.partialDueDate,
    );
    if (dates == null) return;
    await services.invoices.save(
      companyId: companyId,
      invoice: now.copyWith(
        date: dates.date,
        dueDate: dates.dueDate,
        partialDueDate: dates.partialDueDate,
      ),
    );
  }
}

class QuoteDraftDates extends DraftDatesSource<Quote> {
  const QuoteDraftDates(this.services, this.companyId);

  final Services services;
  final String companyId;

  @override
  DraftDateProblem? problemOf(Quote doc) => !doc.isDraft
      ? null
      : draftDateProblem(
          Date.today(),
          date: doc.date,
          dueDate: doc.dueDate,
          partialDueDate: doc.partialDueDate,
        );

  @override
  Future<bool> canUseToday(Quote doc) async =>
      problemOf(doc)?.oldDate != null &&
      !doc.isDeleted &&
      _may(services, 'edit_quote');

  @override
  Future<void> useToday(Quote doc) async {
    final now =
        await services.quotes.watch(companyId: companyId, id: doc.id).first ??
        doc;
    final dates = _datesOf(
      now.isDraft,
      now.date,
      now.dueDate,
      now.partialDueDate,
    );
    if (dates == null) return;
    await services.quotes.save(
      companyId: companyId,
      quote: now.copyWith(
        date: dates.date,
        dueDate: dates.dueDate,
        partialDueDate: dates.partialDueDate,
      ),
    );
  }
}

bool _may(Services services, String permission) =>
    services.auth.session.value?.currentCompany?.can(permission) ?? false;

DraftDates? _datesOf(bool isDraft, Date? date, Date? due, Date? partialDue) =>
    isDraft
    ? draftDatesFrom(
        Date.today(),
        date: date,
        dueDate: due,
        partialDueDate: partialDue,
      )
    : null;

/// The same question for a list's selection, asked once with how many it is
/// about. Asked before the email is written ([preflight]), but the drafts are
/// dated only once it is ([prepare]), so cancelling there changes nothing.
///
/// Built with its bulk action: one run calls both, in that order.
class DraftDatesBulkCheck<T> {
  DraftDatesBulkCheck(this._sourceOf);

  final DraftDatesSource<T> Function(BuildContext context) _sourceOf;

  List<T> _toDate = const [];

  /// [eligible], or null to cancel.
  Future<List<Object?>?> preflight(
    BuildContext context,
    List<Object?>? eligible,
  ) async {
    _toDate = const [];
    if (eligible == null || !context.mounted) return null;
    final source = _sourceOf(context);
    final flagged = [
      for (final doc in eligible.cast<T>())
        if (source.problemOf(doc) != null) doc,
    ];
    if (flagged.isEmpty) return eligible;
    // Offered only when it would hold for every draft with an old date: one
    // the user may not change would go out as it is, without a word.
    var canUseToday = false;
    for (final doc in flagged) {
      if (source.problemOf(doc)?.oldDate == null) continue;
      canUseToday = await source.canUseToday(doc);
      if (!canUseToday) break;
    }
    if (!context.mounted) return null;
    final answer = await showDraftDateDialog(
      context,
      lines: [
        context.tr('drafts_with_old_dates', {'count': '${flagged.length}'}),
      ],
      canUseToday: canUseToday,
    );
    if (answer == null) return null;
    if (answer == DraftDateAnswer.useToday) _toDate = flagged;
    return eligible;
  }

  /// [compose]'s answer, with the drafts dated today first if that was asked.
  Future<R?> prepare<R>(
    BuildContext context,
    Future<R?> Function(BuildContext context) compose,
  ) async {
    final toDate = _toDate;
    _toDate = const [];
    final source = _sourceOf(context);
    final result = await compose(context);
    if (result == null) return null;
    try {
      for (final doc in toDate) {
        await source.useToday(doc);
      }
    } on Object catch (e) {
      // Nothing is emailed with the dates the user asked to change.
      if (context.mounted) Notify.error(context, context.tr('error'), error: e);
      return null;
    }
    return result;
  }
}

/// The active company's [InvoiceDraftDates], for a list's bulk action.
DraftDatesSource<Invoice> invoiceDraftDates(BuildContext context) {
  final services = context.read<Services>();
  return InvoiceDraftDates(
    services,
    services.auth.session.value!.currentCompanyId,
  );
}

/// The active company's [QuoteDraftDates], for a list's bulk action.
DraftDatesSource<Quote> quoteDraftDates(BuildContext context) {
  final services = context.read<Services>();
  return QuoteDraftDates(
    services,
    services.auth.session.value!.currentCompanyId,
  );
}
