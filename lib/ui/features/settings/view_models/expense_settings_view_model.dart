import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/domain/expense_invoice_line_item.dart';
import 'package:admin/domain/expenses/company_expense_markup.dart';
import 'package:admin/domain/expenses/expense_markup.dart';
import 'package:admin/domain/expenses/expense_markup_default.dart';
import 'package:admin/ui/features/settings/view_models/plan_gated_settings_check.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';

/// State holder for Settings → Expense Settings. Mixes top-level `company.*`
/// expense toggles (mark_paid, should_be_invoiced, convert_expense_currency,
/// invoice_expense_documents, notify_vendor_when_paid, the mailbox block,
/// and the expense-tax pair) with the cascade
/// `company.settings.defaultExpensePaymentTypeId` field. All lifecycle plumbing
/// (load/watch/dirty/reset/save and the override-binding machinery) lives on
/// [SettingsDraftViewModel] — same one-line subclass pattern as
/// `TaskSettingsViewModel` / `ProductSettingsViewModel`.
///
/// Plus the default expense markup, in one of two places:
///
/// * the company's percent and minimum ([CompanyExpenseMarkup]), each once the
///   server has sent it: company settings like any other here, checked
///   against the server's copy ([PlanGatedSettingsCheck]) since a free hosted
///   plan keeps only the settings the server lists for it;
/// * the user's own percent ([ExpenseMarkupDefault], a synced `flutter_`
///   setting) until then. It is part of the page's draft (dirty, Save, Discard
///   and its Undo cover it), but it is saved through
///   [UserSettingsRepository.patchSettings], and only when it changed, so a
///   page whose only change is that sends no company PUT.
///
/// A user who set their own before the company could have one keeps it while
/// the company has none ([ownPercentInUse]): the page says so, and offers it
/// to everyone ([useOwnPercentForEveryone]) or takes it away
/// ([removeOwnPercent]).
class ExpenseSettingsViewModel extends SettingsDraftViewModel
    with PlanGatedSettingsCheck {
  ExpenseSettingsViewModel({
    required super.repo,
    required super.companyId,
    this.sendNow,
    this.userSettings,
    this.useCommaAsDecimalPlace = false,
    String Function(Decimal markup)? formatMarkup,
    String Function(Decimal minimum)? formatMinimum,
    this.markupNotSavedMessage = "Your default markup couldn't be saved.",
  }) : _formatMarkup = formatMarkup,
       _formatMinimum = formatMinimum;

  @override
  final Future<void> Function()? sendNow;

  /// What [submitError] says when the markup can't be kept: no settings row
  /// on the device yet (a login stores it), so `patchSettings` would write
  /// nothing.
  final String markupNotSavedMessage;
  String? _markupError;

  @override
  String? get submitError => _markupError ?? super.submitError;

  /// Null where the page is shown without one (a test): the user's own markup
  /// is then never loaded or saved.
  final UserSettingsRepository? userSettings;

  /// How an amount is typed: the company's decimal separator.
  final bool useCommaAsDecimalPlace;

  final String Function(Decimal markup)? _formatMarkup;
  final String Function(Decimal minimum)? _formatMinimum;

  // -- The company's ----------------------------------------------------------

  /// A company value as it is being typed; null while it isn't.
  final Map<CompanyExpenseMarkup, String> _typed = {};

  /// Set by [useOwnPercentForEveryone]: once the company has a percent, the
  /// user's own goes.
  bool _sharingOwn = false;

  /// The server has the company's default percent; until then the page edits
  /// the user's own.
  bool get companyHasPercent => CompanyExpenseMarkup.percent.isSeen(_raw);

  /// The server has the company's minimum; until then the page has none.
  bool get companyHasMinimum => CompanyExpenseMarkup.minimum.isSeen(_raw);

  Map<String, dynamic>? get _raw => draftValue?.rawSettings;

  Decimal? _parse(CompanyExpenseMarkup setting, String text) =>
      switch (setting) {
        CompanyExpenseMarkup.percent => parseExpenseMarkupPercent(
          text,
          useCommaAsDecimalPlace: useCommaAsDecimalPlace,
        ),
        CompanyExpenseMarkup.minimum => parseMinimumMarkup(
          text,
          useCommaAsDecimalPlace: useCommaAsDecimalPlace,
        ),
      };

  /// The typed text while it is what the draft holds or can't be read; else
  /// the draft's own value, which a refresh may have changed under it.
  String _companyText(CompanyExpenseMarkup setting) {
    final value = setting.read(_raw);
    final typed = _typed[setting];
    if (typed != null) {
      final parsed = _parse(setting, typed);
      if (parsed == null || parsed == value) return typed;
    }
    return _text(
      value,
      setting == CompanyExpenseMarkup.percent ? _formatMarkup : _formatMinimum,
    );
  }

  void _typeCompany(CompanyExpenseMarkup setting, String text) {
    _typed[setting] = text;
    final value = _parse(setting, text);
    value == null ? notifyListeners() : _setCompany(setting, value);
  }

  void _setCompany(CompanyExpenseMarkup setting, Decimal value) {
    final saved = initialValue?.rawSettings;
    updateCompany(
      (c) => c.copyWith(
        rawSettings: setting.isSeen(saved) && setting.read(saved) == value
            // The value it was saved with, in the server's own form: not a
            // change.
            ? {...c.rawSettings, setting.key: saved![setting.key]}
            : setting.write(c.rawSettings, value),
      ),
    );
  }

  bool get _companyValid =>
      _typed.entries.every((e) => _parse(e.key, e.value) != null);

  @override
  String planGatedFingerprint(Company company) => [
    for (final s in CompanyExpenseMarkup.values) s.read(company.rawSettings),
  ].join(' ');

  // -- The user's own percent -------------------------------------------------

  /// As last loaded or saved; null for none.
  Decimal? _own;

  /// What is typed over it; null while nothing is.
  String? _ownTyped;

  /// What is typed, else what is saved; null while what is typed is no valid
  /// percent. Text left invalid when the company's setting arrived, which
  /// takes the field, counts as untyped: nothing would show why Save is held.
  Decimal? get _ownValue {
    final typed = _ownTyped;
    final saved = _own ?? Decimal.zero;
    if (typed == null) return saved;
    return _parse(CompanyExpenseMarkup.percent, typed) ??
        (companyHasPercent ? saved : null);
  }

  bool get _ownDirty =>
      _ownTyped != null && _ownValue != (_own ?? Decimal.zero);

  /// The user's own percent while it is what they bill with, the company
  /// having the setting but no percent in it; null otherwise.
  Decimal? get ownPercentInUse {
    final own = _ownValue;
    return companyHasPercent &&
            own != null &&
            own > Decimal.zero &&
            CompanyExpenseMarkup.percent.read(_raw) == Decimal.zero
        ? own
        : null;
  }

  /// Puts the user's own percent in the company's field. Saved with the page,
  /// which then clears their own.
  void useOwnPercentForEveryone() {
    final own = ownPercentInUse;
    if (own == null) return;
    _sharingOwn = true;
    _typed.remove(CompanyExpenseMarkup.percent);
    _setCompany(CompanyExpenseMarkup.percent, own);
  }

  /// Takes the user's own percent away, once the page is saved.
  void removeOwnPercent() {
    _ownTyped = '';
    notifyListeners();
  }

  // -- The fields -------------------------------------------------------------

  /// The default markup as typed; empty for none.
  String get markupText => companyHasPercent
      ? _companyText(CompanyExpenseMarkup.percent)
      : _ownTyped ?? _text(_own, _formatMarkup);

  /// The least it adds, as typed; empty for none.
  String get minimumText => _companyText(CompanyExpenseMarkup.minimum);

  bool get markupValid => _companyValid && _ownValue != null;

  void setMarkupText(String text) {
    if (companyHasPercent) {
      _typeCompany(CompanyExpenseMarkup.percent, text);
      return;
    }
    _ownTyped = text;
    notifyListeners();
  }

  void setMinimumText(String text) =>
      _typeCompany(CompanyExpenseMarkup.minimum, text);

  static String _text(Decimal? value, String Function(Decimal)? format) =>
      value == null || value <= Decimal.zero
      ? ''
      : format?.call(value) ?? value.toString();

  // -- Lifecycle --------------------------------------------------------------

  @override
  Future<void> load() async {
    await super.load();
    final repo = userSettings;
    if (repo == null) return;
    Map<String, dynamic>? settings;
    try {
      settings = await repo.getSettings(companyId);
    } catch (_) {}
    _own = ExpenseMarkupDefault.fromSettings(settings);
    notifyListeners();
  }

  @override
  bool get isDirty => super.isDirty || !_companyValid || _ownDirty;

  void _forgetTyped() {
    _typed.clear();
    _ownTyped = null;
    _sharingOwn = false;
  }

  @override
  void onReset() => _forgetTyped();

  @override
  Object? draftSnapshot() => _ExpenseSettingsSnapshot(
    super.draftSnapshot(),
    typed: Map.of(_typed),
    ownTyped: _ownTyped,
    sharingOwn: _sharingOwn,
  );

  @override
  void restoreDraftSnapshot(Object snapshot) {
    if (snapshot is! _ExpenseSettingsSnapshot) return;
    _forgetTyped();
    _typed.addAll(snapshot.typed);
    _ownTyped = snapshot.ownTyped;
    _sharingOwn = snapshot.sharingOwn;
    final company = snapshot.company;
    if (company != null) {
      super.restoreDraftSnapshot(company);
    } else {
      notifyListeners();
    }
  }

  @override
  Future<Company?> save() async {
    // The field shows why; Save is held back while it does.
    if (!markupValid) return null;
    _markupError = null;
    Company? saved = initialCompany ?? const Company();
    if (super.isDirty) {
      saved = await super.save();
      if (saved == null) return null;
    }
    if (_ownDirty) {
      final own = _ownValue;
      try {
        await _saveOwn(own);
      } catch (_) {
        _markupError = markupNotSavedMessage;
        notifyListeners();
        return null;
      }
    } else if (_sharingOwn && await _companyPercentArrived()) {
      // The company's is the one in use now, so failing to clear theirs
      // changes nothing they bill.
      try {
        await _saveOwn(null);
      } catch (_) {}
    }
    _forgetTyped();
    notifyListeners();
    return saved;
  }

  /// `patchSettings` is a no-op without the row a login stores, and answers
  /// false for that as for no change: ask first, so a default that went
  /// nowhere never reads as saved.
  Future<void> _saveOwn(Decimal? value) async {
    final repo = userSettings;
    if (repo != null) {
      if (await repo.getSettings(companyId) == null) {
        throw StateError('no settings row');
      }
      await repo.patchSettings(
        companyId: companyId,
        patch: ExpenseMarkupDefault.patch(value),
      );
    }
    _own = value == null || value <= Decimal.zero ? null : value;
  }

  /// Whether the server holds the company's percent. While the save still
  /// waits in the outbox (offline), or was refused, the user's own stays: it
  /// is out of use behind the company's, and is all they have if that save
  /// never lands.
  Future<bool> _companyPercentArrived() async {
    try {
      if (await repo.hasUnacceptedEdit(companyId)) return false;
      final stored = await repo.get(companyId);
      return CompanyExpenseMarkup.percent.read(stored?.rawSettings) >
          Decimal.zero;
    } catch (_) {
      return false;
    }
  }
}

class _ExpenseSettingsSnapshot {
  const _ExpenseSettingsSnapshot(
    this.company, {
    required this.typed,
    required this.ownTyped,
    required this.sharingOwn,
  });

  final Object? company;
  final Map<CompanyExpenseMarkup, String> typed;
  final String? ownTyped;
  final bool sharingOwn;
}
