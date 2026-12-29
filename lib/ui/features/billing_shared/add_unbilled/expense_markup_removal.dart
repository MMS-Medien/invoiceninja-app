import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart';

/// The markup a one-tap Invoice expense applied (the default), which
/// its toast's Remove takes back off the new invoice's lines.
///
/// The invoice is a draft handed to the editor through
/// `Services.stageCreateDraft` (a new invoice) or `goEntityEditWithDraft` (an
/// existing one with lines added), so the editor that opens on it is not known
/// here. The removal is tied to the draft object instead ([attachTo]) and
/// the invoice editor ties itself to the removal when it takes that draft
/// ([bindEditor]); Remove then edits the open form, like any other change,
/// and nothing is saved until the user saves.
///
/// Only lines still at their marked-up price go back: a price the user has
/// changed since is theirs.
class ExpenseMarkupRemoval {
  factory ExpenseMarkupRemoval({
    required List<LineItem> marked,
    required List<LineItem> plain,
  }) {
    final before = _costsOf(plain);
    return ExpenseMarkupRemoval._(
      _costsOf(marked)..removeWhere((id, cost) => cost == before[id]),
      before,
    );
  }

  ExpenseMarkupRemoval._(this._costs, this._plain);

  static Map<String, Decimal> _costsOf(List<LineItem> lines) => {
    for (final line in lines)
      if ((line.expenseId ?? '').isNotEmpty) line.expenseId!: line.cost,
  };

  /// The markup put no line's price up (a refund, which no minimum is added
  /// to), so there is nothing to take off.
  bool get isEmpty => _costs.isEmpty;

  /// expense id → the marked-up cost its line was given, where the markup
  /// changed it.
  final Map<String, Decimal> _costs;

  /// expense id → the cost without the markup.
  final Map<String, Decimal> _plain;

  static final Expando<ExpenseMarkupRemoval> _byDraft = Expando(
    'ExpenseMarkupRemoval',
  );

  WeakReference<GenericBillingDocEditViewModel<Object?>>? _editor;
  bool _removed = false;

  /// Ties this removal to [draft], the create draft the invoice editor will
  /// open on.
  void attachTo(Object draft) => _byDraft[draft] = this;

  /// Called by the invoice editor for the create draft it opened on: when a
  /// removal was attached to it, Remove reaches [vm].
  static void bindEditor(
    Object draft,
    GenericBillingDocEditViewModel<Object?> vm,
  ) {
    _byDraft[draft]?._editor = WeakReference(vm);
  }

  /// Puts each expense line still at its marked-up price back to the price
  /// without the markup, once.
  ExpenseMarkupRemovalResult remove() {
    if (_removed) return ExpenseMarkupRemovalResult.alreadyRemoved;
    final vm = _editor?.target;
    if (vm == null || vm.isDisposed) {
      return ExpenseMarkupRemovalResult.editorGone;
    }
    var changed = false;
    final lines = [
      for (final line in vm.lineItemsOf(vm.draft))
        if (_costs[line.expenseId ?? ''] case final marked?
            when line.cost == marked && _plain[line.expenseId] != null)
          () {
            changed = true;
            return line.copyWith(cost: _plain[line.expenseId]!);
          }()
        else
          line,
    ];
    if (!changed) return ExpenseMarkupRemovalResult.nothingLeft;
    _removed = true;
    vm.replaceLineItems(lines);
    return ExpenseMarkupRemovalResult.removed;
  }
}

/// What [ExpenseMarkupRemoval.remove] did.
enum ExpenseMarkupRemovalResult {
  /// The markup is off the lines still at their marked-up price.
  removed,

  /// It was taken off before.
  alreadyRemoved,

  /// The invoice's editor is gone (saved, or closed): its lines can only be
  /// edited there now.
  editorGone,

  /// Every marked-up line's price was changed since.
  nothingLeft,
}
