import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/domain/billing/invoice_lock.dart';
import 'package:admin/domain/billing/untaxed_lines.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/billing_shared/billing_doc_type.dart';
import 'package:admin/ui/features/billing_shared/seed_billing_create_defaults.dart';
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart';
import 'package:admin/utils/bidi.dart';

/// "2 lines have no tax", with a button that puts the company's default tax on
/// them (invoiceninja#13241, #10123): a picked product brings the default with
/// it, a line typed by hand has none. Offered, never filled in by itself, and
/// a save never waits on it (docs/default-line-tax-offer.md).
///
/// **Always in the tree**, drawing nothing while there is nothing to offer: it
/// appears while a line is being typed, so what it goes by is loaded already
/// and nothing around the field the user is in changes (docs/form-fields.md).
class DefaultLineTaxOffer<T extends BillingDocFields> extends StatefulWidget {
  const DefaultLineTaxOffer({
    super.key,
    required this.type,
    required this.vm,
    this.pinned = false,
  });

  final BillingDocType type;
  final BillingDocEditViewModel<T> vm;

  /// Pinned under the scrolling Items tab, so it carries the tab's gutter and a
  /// line above it; else it sits under the table, in the page.
  final bool pinned;

  @override
  State<DefaultLineTaxOffer<T>> createState() => _DefaultLineTaxOfferState<T>();
}

class _DefaultLineTaxOfferState<T extends BillingDocFields>
    extends State<DefaultLineTaxOffer<T>> {
  StreamSubscription<Company?>? _companySub;
  Company? _company;

  /// The parties [_exempt] is about, by id.
  List<String>? _parties;
  final _partySubs = <StreamSubscription<bool?>>[];

  /// Whether each is tax exempt; null while not known, which offers nothing:
  /// the server takes every tax off an exempt party's document.
  List<bool?> _exempt = const [];

  @override
  void initState() {
    super.initState();
    _companySub = context
        .read<Services>()
        .company
        .watchCompany(widget.vm.companyId)
        .listen((company) {
          if (mounted) setState(() => _company = company);
        }, onError: (Object _) {});
    _followParties();
  }

  /// The layout rebuilds this on every change of the view model, so a client
  /// picked on another tab arrives here.
  @override
  void didUpdateWidget(DefaultLineTaxOffer<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _followParties();
  }

  @override
  void dispose() {
    _companySub?.cancel();
    _dropParties();
    super.dispose();
  }

  /// The client. On a purchase order the vendor, and a client too where it has
  /// one: the server goes by the client first (`$invoice->client ??
  /// $invoice->vendor`).
  void _followParties() {
    final draft = widget.vm.draft;
    final order = widget.type.party == BillingDocParty.vendor;
    final parties = [draft.clientId, order ? draft.vendorId : ''];
    if (listEquals(parties, _parties)) return;
    _dropParties();
    _parties = parties;
    _exempt = [for (final id in parties) id.isEmpty ? false : null];
    final services = context.read<Services>();
    final companyId = widget.vm.companyId;
    if (parties[0].isNotEmpty) {
      _watchExempt(
        0,
        services.clients
            .watch(companyId: companyId, id: parties[0])
            .map((client) => client?.isTaxExempt),
      );
    }
    if (parties[1].isNotEmpty) {
      _watchExempt(
        1,
        services.vendors
            .watch(companyId: companyId, id: parties[1])
            .map((vendor) => vendor?.isTaxExempt),
      );
    }
  }

  void _watchExempt(int at, Stream<bool?> exempt) => _partySubs.add(
    exempt.listen((value) {
      if (mounted && value != _exempt[at]) setState(() => _exempt[at] = value);
    }, onError: (Object _) {}),
  );

  void _dropParties() {
    for (final sub in _partySubs) {
      unawaited(sub.cancel());
    }
    _partySubs.clear();
  }

  /// The default taxes a line may be offered, by slot; empty for no offer. The
  /// cheap questions, asked before the lines are looked at.
  Map<int, LineTax> _taxes() {
    final vm = widget.vm;
    final draft = vm.draft;
    final company = _company;
    final settings = vm.isCreate ? vm.createCascade : vm.editCascade;
    if (company == null ||
        settings == null ||
        _exempt.any((exempt) => exempt != false) ||
        vm.lineTaxOfferDismissed ||
        // Where the default tax rate is a line's: with document taxes it is
        // the document's, and calculated taxes leave none to pick
        // (`tax_settings_body.dart`).
        company.calculateTaxes ||
        _quickbooksTaxes(company) ||
        company.enabledTaxRates > 0 ||
        company.enabledItemTaxRates < 1 ||
        _isTaxed(draft) ||
        draft.isDeleted) {
      return const {};
    }
    final saved = vm.original;
    if (saved is Invoice &&
        invoiceLockReasonFrom(saved, settings) != InvoiceLockReason.none) {
      return const {};
    }
    return {
      for (final MapEntry(key: slot, value: tax) in defaultTaxTiers(
        settings,
        enabledTaxRates: company.enabledItemTaxRates,
        clientTaxExempt: false,
      ).entries)
        if (tax.name.isNotEmpty) slot: tax,
    };
  }

  /// Whether QuickBooks works out this company's taxes: the server then puts
  /// its answer over an invoice's line taxes on save
  /// (`AstTaxResponseProcessor`), and the other documents become invoices.
  static bool _quickbooksTaxes(Company company) {
    final settings = company.quickbooks?['settings'];
    return settings is Map && settings['automatic_taxes'] == true;
  }

  /// A document tax from before the company turned those off: it covers the
  /// lines already.
  static bool _isTaxed(BillingDocFields d) =>
      d.taxName1.isNotEmpty ||
      d.taxName2.isNotEmpty ||
      d.taxName3.isNotEmpty ||
      d.taxRate1 != Decimal.zero ||
      d.taxRate2 != Decimal.zero ||
      d.taxRate3 != Decimal.zero;

  /// "VAT 20%", or the name alone when it says the rate itself.
  String _label(BuildContext context, LineTax tax) {
    final comma = _company?.useCommaAsDecimalPlace ?? false;
    final raw = tax.rate.toString();
    final rate = '${comma ? raw.replaceAll('.', ',') : raw}%';
    final name = ownDirection(context, tax.name);
    return tax.name.contains(rate) ? name : '$name ${ltrValue(context, rate)}';
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final taxes = _taxes();
    final count = taxes.isEmpty ? 0 : vm.untaxedLines.length;
    if (count == 0) return const SizedBox.shrink();
    final tokens = context.inTheme;
    final target = Env.isTouchPrimary ? InSizes.touchTarget : 36.0;
    final add = context.tr('gallery_add_title', {
      'name': taxes.values.map((tax) => _label(context, tax)).join(', '),
    });
    final row = Row(
      children: [
        Icon(Icons.info_outline, size: 16, color: tokens.ink3),
        Expanded(
          // The button goes under the text where a long tax name, or large
          // text, leaves no room beside it.
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Inset as the button's label is, so the two line up when the
              // button goes under it.
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: InSpacing.sm),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    count == 1
                        ? context.tr('lines_without_tax_one')
                        : context.tr('lines_without_tax', {'count': '$count'}),
                    style: TextStyle(fontSize: 13, color: tokens.ink2),
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: Size(64, target),
                  padding: const EdgeInsets.symmetric(horizontal: InSpacing.sm),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: tokens.accentInk,
                ),
                onPressed: vm.isSaving ? null : () => vm.taxUntaxedLines(taxes),
                child: Text(add, semanticsLabel: stripBidiControls(add)),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: context.tr('dismiss'),
          onPressed: vm.dismissLineTaxOffer,
          icon: Icon(Icons.close, size: 16, color: tokens.ink3),
          padding: EdgeInsets.zero,
          // Standard, or the desktop theme's compact density takes 8 off the
          // explicit size (docs/touch-targets.md, trap 2).
          visualDensity: VisualDensity.standard,
          constraints: BoxConstraints.tightFor(width: target, height: target),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
        ),
      ],
    );
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: widget.pinned
          ? DecoratedBox(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: tokens.border)),
              ),
              child: Padding(
                padding: EdgeInsetsDirectional.only(
                  start: InSpacing.lg(context),
                  end: InSpacing.sm,
                ),
                child: row,
              ),
            )
          : Padding(
              padding: const EdgeInsetsDirectional.only(top: InSpacing.sm),
              child: row,
            ),
    );
  }
}
