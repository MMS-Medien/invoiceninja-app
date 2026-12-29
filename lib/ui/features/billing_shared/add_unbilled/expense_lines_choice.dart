import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/domain/expense_invoice_line_item.dart';
import 'package:admin/domain/expenses/expense_markup.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/utils/field_text_direction.dart';
import 'package:admin/ui/core/widgets/back_dismissible_menu_anchor.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/utils/formatting.dart';

/// The words of each [ExpenseLineGrouping]: its name and what it does.
extension ExpenseLineGroupingText on ExpenseLineGrouping {
  String label(BuildContext context) => context.tr(switch (this) {
    ExpenseLineGrouping.perExpense => 'expense_lines_per_expense',
    ExpenseLineGrouping.byCategory => 'expense_lines_by_category',
    ExpenseLineGrouping.byVendor => 'expense_lines_by_vendor',
    ExpenseLineGrouping.byDate => 'expense_lines_by_date',
  });

  /// The closed control's short form ("Grouped by category").
  String shortLabel(BuildContext context) => context.tr(switch (this) {
    ExpenseLineGrouping.perExpense => 'expense_lines_per_expense',
    ExpenseLineGrouping.byCategory => 'expense_lines_by_category_short',
    ExpenseLineGrouping.byVendor => 'expense_lines_by_vendor_short',
    ExpenseLineGrouping.byDate => 'expense_lines_by_date_short',
  });

  String help(BuildContext context) => context.tr(switch (this) {
    ExpenseLineGrouping.perExpense => 'expense_lines_per_expense_help',
    ExpenseLineGrouping.byCategory => 'expense_lines_by_category_help',
    ExpenseLineGrouping.byVendor => 'expense_lines_by_vendor_help',
    ExpenseLineGrouping.byDate => 'expense_lines_by_date_help',
  });
}

/// "No headings" / "1 heading" / "3 headings": what a grouping adds, since
/// the line count never changes (one line per expense).
String expenseHeadingsText(BuildContext context, int headings) => headings == 0
    ? context.tr('expense_lines_no_headings')
    : context.tr(
        headings == 1
            ? 'expense_lines_one_heading'
            : 'expense_lines_n_headings',
        {'count': '$headings'},
      );

/// [text] with each → turned to ← when [rtl]: an arrow from one value to the
/// next reads the other way in a right-to-left line.
String pointArrows(String text, {required bool rtl}) =>
    rtl ? text.replaceAll('→', '←') : text;

/// "4 expenses → 4 lines" (← in a right-to-left language).
String expenseLinesSummary(BuildContext context, int expenses) => pointArrows(
  context.tr('expense_lines_summary', {
    'expenses': context.tr(
      expenses == 1 ? 'expense_lines_one_expense' : 'expense_lines_n_expenses',
      {'count': '$expenses'},
    ),
    'lines': context.tr(
      expenses == 1 ? 'task_lines_one_line' : 'task_lines_n_lines',
      {'count': '$expenses'},
    ),
  }),
  rtl: Directionality.of(context) == TextDirection.rtl,
);

/// [markup] as a percent ("10%"), the company's way; plain without a
/// [formatter].
String expenseMarkupPercentText(Decimal markup, Formatter? formatter) =>
    formatter?.percent(markup.toDouble()) ?? '$markup%';

/// [markup] as the markup field's text: empty for none, the company's
/// decimal separator otherwise.
String expenseMarkupInputText(Decimal? markup, Formatter? formatter) {
  if (markup == null || markup <= Decimal.zero) return '';
  return formatter?.inputAmount(markup.toDouble()) ?? markup.toString();
}

/// The percent the field's [text] stands for: zero for blank, null for text
/// that is no valid markup ([parseExpenseMarkupPercent]).
Decimal? expenseMarkupFromText(String text, Formatter? formatter) =>
    parseExpenseMarkupPercent(
      text,
      useCommaAsDecimalPlace:
          formatter?.settings.useCommaAsDecimalPlace ?? false,
    );

/// [minimum] as the minimum field's text: empty for none, else an amount in
/// [currencyId] (the company's when null).
String minimumMarkupInputText(
  Decimal? minimum,
  Formatter? formatter, {
  String? currencyId,
}) {
  if (minimum == null || minimum <= Decimal.zero) return '';
  return formatter?.inputMoney(minimum, currencyId: currencyId) ??
      minimum.toString();
}

/// The minimum the field's [text] stands for: zero for blank, null for text
/// that is no valid amount ([parseMinimumMarkup]).
Decimal? minimumMarkupFromText(String text, Formatter? formatter) =>
    parseMinimumMarkup(
      text,
      useCommaAsDecimalPlace:
          formatter?.settings.useCommaAsDecimalPlace ?? false,
    );

/// A markup as it is typed: the percent and the minimum, both as text. The
/// Add items sheet, its phone sheet and the Add To Invoice dialog hold one of
/// these, so none can carry the percent without the minimum.
@immutable
class ExpenseMarkupInput {
  const ExpenseMarkupInput({this.percent = '', this.minimum = ''});

  /// [markup] as text, its minimum an amount in [currencyId].
  ExpenseMarkupInput.of(
    ExpenseMarkup markup,
    Formatter? formatter, {
    String? currencyId,
  }) : percent = expenseMarkupInputText(markup.percent, formatter),
       minimum = minimumMarkupInputText(
         markup.minimum,
         formatter,
         currencyId: currencyId,
       );

  final String percent;
  final String minimum;

  /// What was typed, or null while either field is not valid.
  ExpenseMarkup? read(Formatter? formatter) {
    final percent = expenseMarkupFromText(this.percent, formatter);
    final minimum = minimumMarkupFromText(this.minimum, formatter);
    return percent == null || minimum == null
        ? null
        : ExpenseMarkup(percent: percent, minimum: minimum);
  }

  ExpenseMarkupInput copyWith({String? percent, String? minimum}) =>
      ExpenseMarkupInput(
        percent: percent ?? this.percent,
        minimum: minimum ?? this.minimum,
      );
}

/// A percent box for an expense markup, read through
/// [parseExpenseMarkupPercent]: blank is none, anything else must be 0 to
/// 1000. With a [label] it is a labelled form field whose error shows under
/// it; without one it is the strip's small inline box, whose invalid state
/// is its error border (the strip says why beside it).
class ExpenseMarkupField extends StatelessWidget {
  const ExpenseMarkupField({
    super.key,
    required this.text,
    required this.onChanged,
    this.formatter,
    this.label,
    this.width = 96,
  });

  /// The text as the caller holds it; the field follows a change made
  /// elsewhere (the phone sheet, a reset).
  final String text;
  final ValueChanged<String> onChanged;
  final Formatter? formatter;
  final String? label;
  final double width;

  @override
  Widget build(BuildContext context) => _MarkupBox(
    fieldKey: const Key('expense_markup_field'),
    text: text,
    onChanged: onChanged,
    isValid: (text) => expenseMarkupFromText(text, formatter) != null,
    suffix: '%',
    label: label,
    name: context.tr('markup'),
    error: context.tr('expense_markup_invalid'),
    width: width,
  );
}

/// The box for the least a markup adds to each expense, an amount in
/// [currencyId] (the company's when null), read through [parseMinimumMarkup].
/// Labelled or inline as [ExpenseMarkupField] is.
class MinimumMarkupField extends StatelessWidget {
  const MinimumMarkupField({
    super.key,
    required this.text,
    required this.onChanged,
    this.formatter,
    this.currencyId,
    this.label,
    this.width = 104,
  });

  final String text;
  final ValueChanged<String> onChanged;
  final Formatter? formatter;
  final String? currencyId;
  final String? label;
  final double width;

  @override
  Widget build(BuildContext context) => _MarkupBox(
    fieldKey: const Key('minimum_markup_field'),
    text: text,
    onChanged: onChanged,
    isValid: (text) => minimumMarkupFromText(text, formatter) != null,
    prefix: formatter?.currencySymbolFor(currencyId: currencyId) ?? '',
    label: label,
    name: context.tr('minimum_markup'),
    error: context.tr('invalid_amount'),
    width: width,
  );
}

class _MarkupBox extends StatefulWidget {
  const _MarkupBox({
    required this.fieldKey,
    required this.text,
    required this.onChanged,
    required this.isValid,
    this.prefix = '',
    this.suffix = '',
    required this.label,
    required this.name,
    required this.error,
    required this.width,
  });

  final Key fieldKey;
  final String text;
  final ValueChanged<String> onChanged;
  final bool Function(String text) isValid;

  /// The currency's symbol before an amount, as on a product's price.
  final String prefix;

  /// The unit after the value: "%".
  final String suffix;
  final String? label;

  /// What a screen reader calls the box when it has no [label].
  final String name;
  final String error;
  final double width;

  @override
  State<_MarkupBox> createState() => _MarkupBoxState();
}

class _MarkupBoxState extends State<_MarkupBox> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.text,
  );

  @override
  void didUpdateWidget(covariant _MarkupBox old) {
    super.didUpdateWidget(old);
    if (widget.text != _controller.text && widget.text != old.text) {
      _controller.value = TextEditingValue(
        text: widget.text,
        selection: TextSelection.collapsed(offset: widget.text.length),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = FormSaveScope.maybeOf(context);
    final invalid = !widget.isValid(_controller.text);
    final label = widget.label;
    final field = TextField(
      key: widget.fieldKey,
      controller: _controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textDirection: ltrValueDirection(ltr: true),
      textAlign: TextAlign.end,
      autocorrect: false,
      enableSuggestions: false,
      textInputAction: TextInputAction.done,
      onChanged: (text) {
        setState(() {});
        widget.onChanged(text);
      },
      onSubmitted: scope == null ? null : (_) => scope.trySubmit(),
      decoration: InputDecoration(
        // lint: allow-inside-label wrapped in a LabeledField below when it has one
        labelText: label,
        hintText: '0',
        prefixText: widget.prefix.isEmpty ? null : '${widget.prefix} ',
        suffixText: widget.suffix.isEmpty ? null : widget.suffix,
        errorText: label != null && invalid ? widget.error : null,
        errorMaxLines: 3,
        // The inline box has no room for the words: the border says it, and
        // the strip says why.
        error: label == null && invalid ? const SizedBox.shrink() : null,
      ),
    );
    if (label != null) {
      // The width around the label too: a labelled field stretches to its
      // parent, which a row leaves unbounded.
      return SizedBox(
        width: widget.width,
        child: LabeledField(label: label, child: field),
      );
    }
    return Semantics(
      label: widget.name,
      child: SizedBox(width: widget.width, child: field),
    );
  }
}

/// The Add items sheet's strip above its footer, while expenses are picked:
/// "Expense lines [Grouped by category ▾]  Markup [10 %]  4 expenses → 4
/// lines"; with [showMinimum] the markup goes under it, "Markup [10 %]
/// Minimum [$ 5.00]". A menu with a pointer; on a phone one control, "Grouped
/// by category · +10%", opening a sheet with every choice.
class ExpenseLinesStrip extends StatelessWidget {
  const ExpenseLinesStrip({
    super.key,
    required this.grouping,
    required this.expenseCount,
    required this.headingCountFor,
    required this.onGroupingChanged,
    required this.markup,
    required this.onMarkupChanged,
    this.showMinimum = false,
    this.formatter,
    this.currencyId,
    this.linksExpenses = false,
  });

  final ExpenseLineGrouping grouping;
  final int expenseCount;
  final int Function(ExpenseLineGrouping grouping) headingCountFor;
  final ValueChanged<ExpenseLineGrouping> onGroupingChanged;
  final ExpenseMarkupInput markup;
  final ValueChanged<ExpenseMarkupInput> onMarkupChanged;

  /// The company has the minimum setting (`ExpenseBillingContext
  /// .offersMinimum`); without it there is a percent and nothing else.
  final bool showMinimum;
  final Formatter? formatter;

  /// The document's currency, which the minimum is in.
  final String? currencyId;

  /// Saving the document marks each expense invoiced: an invoice only
  /// (`BillingDocType.linksExpenses`). The phone sheet's note, which says
  /// so, shows only then.
  final bool linksExpenses;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final phone = Breakpoints.isPhone(context);
    final typed = markup.read(formatter);
    final labelStyle = TextStyle(color: tokens.ink2, fontSize: 13);
    return Container(
      color: tokens.surfaceAlt,
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: InSpacing.lg(context),
        vertical: InSpacing.xs,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          Widget label(String text, double share, {Key? key}) => ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * share),
            child: Text(
              text,
              key: key,
              style: key == null
                  ? labelStyle
                  : TextStyle(color: tokens.ink3, fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          );
          final lines = _linesRow(context, phone, typed, label);
          return phone || !showMinimum
              ? lines
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [lines, _markupRow(context, label)],
                );
        },
      ),
    );
  }

  /// The phone control's "+10%", "+$5.00" (a minimum alone is what every
  /// expense gets) or "+10% (≥ $5.00)".
  String _markupLabel(ExpenseMarkup markup) {
    final percent = expenseMarkupPercentText(markup.percent, formatter);
    final money =
        formatter?.money(markup.minimum, currencyId: currencyId) ?? '';
    final minimum = money.isEmpty ? '${markup.minimum}' : money;
    if (markup.minimum <= Decimal.zero) return '+$percent';
    if (markup.percent <= Decimal.zero) return '+$minimum';
    return '+$percent (≥ $minimum)';
  }

  Widget _markupRow(
    BuildContext context,
    Widget Function(String text, double share, {Key? key}) label,
  ) {
    final percentValid =
        expenseMarkupFromText(markup.percent, formatter) != null;
    final minimumValid =
        minimumMarkupFromText(markup.minimum, formatter) != null;
    // The boxes grow with the text, or it is cut off; to half again only, so
    // that the row still fits.
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);
    return Padding(
      padding: const EdgeInsets.only(top: InSpacing.xs),
      child: Row(
        children: [
          label(context.tr('markup'), 0.17),
          const SizedBox(width: InSpacing.sm),
          ExpenseMarkupField(
            text: markup.percent,
            onChanged: (t) => onMarkupChanged(markup.copyWith(percent: t)),
            formatter: formatter,
            width: 88 * scale,
          ),
          SizedBox(width: InSpacing.lg(context)),
          label(context.tr('minimum'), 0.17),
          const SizedBox(width: InSpacing.sm),
          MinimumMarkupField(
            text: markup.minimum,
            onChanged: (t) => onMarkupChanged(markup.copyWith(minimum: t)),
            formatter: formatter,
            currencyId: currencyId,
            width: 104 * scale,
          ),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: percentValid && minimumValid
                ? const SizedBox.shrink()
                : _error(
                    context,
                    percentValid ? 'invalid_amount' : 'expense_markup_invalid',
                  ),
          ),
        ],
      ),
    );
  }

  Widget _linesRow(
    BuildContext context,
    bool phone,
    ExpenseMarkup? markup,
    Widget Function(String text, double share, {Key? key}) label,
  ) {
    final tokens = context.inTheme;
    return Row(
      children: [
        // The labels give way first at a large text size (the controls
        // carry their own names for a screen reader), capped at a share of
        // the strip so a control always keeps the rest.
        label(context.tr('expense_lines'), phone ? 0.45 : 0.2),
        const SizedBox(width: InSpacing.sm),
        if (phone)
          Expanded(
            child: _button(
              context,
              // The sheet never leaves an invalid markup behind.
              markup != null && !markup.isNone
                  ? '${grouping.shortLabel(context)} · '
                        '${ltrValue(context, _markupLabel(markup))}'
                  : grouping.shortLabel(context),
              () => _showSheet(context),
              expand: true,
            ),
          )
        else ...[
          // With the markup on a row of its own the menu keeps to the start
          // and the summary to the end; beside it, the menu gives way first.
          if (showMinimum)
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: _menu(context),
              ),
            )
          else ...[
            Flexible(child: _menu(context)),
            SizedBox(width: InSpacing.md(context)),
            label(context.tr('markup'), 0.15),
            const SizedBox(width: InSpacing.sm),
            ExpenseMarkupField(
              text: this.markup.percent,
              onChanged: (t) =>
                  onMarkupChanged(this.markup.copyWith(percent: t)),
              formatter: formatter,
              width: 88,
            ),
          ],
          const SizedBox(width: InSpacing.sm),
          if (showMinimum)
            label(
              expenseLinesSummary(context, expenseCount),
              0.4,
              key: const Key('expense_lines_summary'),
            )
          else
            Expanded(
              child: markup == null
                  ? _error(context, 'expense_markup_invalid')
                  : Text(
                      expenseLinesSummary(context, expenseCount),
                      key: const Key('expense_lines_summary'),
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: tokens.ink3, fontSize: 12),
                    ),
            ),
        ],
      ],
    );
  }

  /// Why a box in the strip has its error border: the box has no room to say.
  Widget _error(BuildContext context, String key) => Text(
    context.tr(key),
    key: const Key('expense_markup_error'),
    textAlign: TextAlign.end,
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(color: context.inTheme.overdue, fontSize: 12),
  );

  Widget _menu(BuildContext context) {
    final tokens = context.inTheme;
    return BackDismissibleMenuAnchor(
      consumeOutsideTap: true,
      menuChildren: [
        for (final g in ExpenseLineGrouping.values)
          MenuItemButton(
            key: Key('expense_lines_${g.id}'),
            leadingIcon: Icon(
              Icons.check,
              size: 18,
              color: g == grouping ? null : Colors.transparent,
            ),
            trailingIcon: Text(
              expenseHeadingsText(context, headingCountFor(g)),
              style: TextStyle(color: tokens.ink3, fontSize: 12),
            ),
            onPressed: () => onGroupingChanged(g),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(g.label(context)),
                  Text(
                    g.help(context),
                    style: TextStyle(color: tokens.ink3, fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
      ],
      builder: (context, controller, _) => _button(
        context,
        grouping.shortLabel(context),
        () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  Widget _button(
    BuildContext context,
    String text,
    VoidCallback onPressed, {
    bool expand = false,
  }) => Semantics(
    label: context.tr('expense_lines'),
    child: OutlinedButton(
      key: const Key('expense_lines_button'),
      style: OutlinedButton.styleFrom(
        minimumSize: Size(64, Env.isTouchPrimary ? InSizes.touchTarget : 36),
        padding: const EdgeInsetsDirectional.only(start: 12, end: 6),
      ),
      onPressed: onPressed,
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Flexible(
            fit: expand ? FlexFit.tight : FlexFit.loose,
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const Icon(Icons.arrow_drop_down, size: 20),
        ],
      ),
    ),
  );

  /// Both choices in one sheet. Each choice applies as it is made, so a
  /// sheet dragged away keeps them; Done only closes it. A percent or a
  /// minimum left invalid when it closes goes back to its last valid one.
  Future<void> _showSheet(BuildContext context) async {
    var current = grouping;
    var typed = markup;
    var lastValid = markup;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      // Four two-line choices and a field outgrow the default 9/16 cap on a
      // landscape phone or at a large text scale.
      isScrollControlled: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) {
          final tokens = sheet.inTheme;
          final valid = typed.read(formatter) != null;
          return Padding(
            // Above the keyboard while the markup is typed.
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(sheet).bottom,
            ),
            child: FormSaveScope(
              onSubmit: () => Navigator.of(sheet).pop(),
              enabled: valid,
              child: SingleChildScrollView(
                padding: EdgeInsetsDirectional.only(
                  bottom: InSpacing.lg(sheet),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: EdgeInsetsDirectional.symmetric(
                        horizontal: InSpacing.lg(sheet),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(
                            header: true,
                            headingLevel: 1,
                            child: Text(
                              sheet.tr('expense_lines'),
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(height: InSpacing.xs),
                          Text(
                            sheet.tr('expense_lines_sheet_help'),
                            style: TextStyle(color: tokens.ink3, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    ExpenseLinesRadioGroup(
                      grouping: current,
                      headingCountFor: headingCountFor,
                      onChanged: (g) {
                        setSheet(() => current = g);
                        onGroupingChanged(g);
                      },
                    ),
                    Padding(
                      padding: EdgeInsetsDirectional.symmetric(
                        horizontal: InSpacing.lg(sheet),
                      ),
                      child: ExpenseMarkupBlock(
                        input: typed,
                        showMinimum: showMinimum,
                        formatter: formatter,
                        currencyId: currencyId,
                        onChanged: (t) {
                          setSheet(() => typed = t);
                          onMarkupChanged(t);
                          lastValid = lastValid.copyWith(
                            percent:
                                expenseMarkupFromText(t.percent, formatter) ==
                                    null
                                ? null
                                : t.percent,
                            minimum:
                                minimumMarkupFromText(t.minimum, formatter) ==
                                    null
                                ? null
                                : t.minimum,
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: InSpacing.sm),
                    Divider(height: 1, color: tokens.border),
                    if (linksExpenses)
                      Padding(
                        padding: EdgeInsetsDirectional.symmetric(
                          horizontal: InSpacing.lg(sheet),
                          vertical: InSpacing.sm,
                        ),
                        child: ExpenseLinesNote(
                          text: sheet.tr('expense_lines_note'),
                        ),
                      )
                    else
                      const SizedBox(height: InSpacing.sm),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: Padding(
                        padding: EdgeInsetsDirectional.symmetric(
                          horizontal: InSpacing.lg(sheet),
                        ),
                        child: FilledButton(
                          key: const Key('expense_lines_done'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(64, 44),
                          ),
                          onPressed: valid
                              ? () => Navigator.of(sheet).pop()
                              : null,
                          child: Text(sheet.tr('done')),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    if (typed.read(formatter) == null) onMarkupChanged(lastValid);
  }
}

/// "Markup [10 %]  Added to each expense's price.": the dialog's and the phone
/// sheet's markup, with what it does (and, given a [defaultPercent], where the
/// default comes from) beside the box. With [showMinimum] the minimum stands
/// beside the percent, or under it where a narrow screen or large text would
/// leave a box too small for its value, and the words go under both.
class ExpenseMarkupBlock extends StatelessWidget {
  const ExpenseMarkupBlock({
    super.key,
    required this.input,
    required this.onChanged,
    this.formatter,
    this.currencyId,
    this.defaultPercent,
    this.showMinimum = false,
  });

  final ExpenseMarkupInput input;
  final ValueChanged<ExpenseMarkupInput> onChanged;
  final Formatter? formatter;

  /// The invoice's currency, which the minimum is in.
  final String? currencyId;

  /// The default percent, null or zero for none.
  final Decimal? defaultPercent;

  /// As [ExpenseLinesStrip.showMinimum].
  final bool showMinimum;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final fallback = defaultPercent;
    final help = fallback == null || fallback <= Decimal.zero
        ? context.tr('expense_markup_help')
        : context.tr('expense_markup_default_help', {
            'percent': expenseMarkupPercentText(fallback, formatter),
          });
    final style = TextStyle(color: tokens.ink3, fontSize: 13);
    if (!showMinimum) {
      // A row, not a wrap: the dialog sizes itself to its content's intrinsic
      // width, which a wrap of a text field can't answer.
      return Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          _percent(context, 120),
          SizedBox(width: InSpacing.md(context)),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(help, style: style),
            ),
          ),
        ],
      );
    }
    // From the screen's width, not a `LayoutBuilder` or a wrap: the dialog
    // sizes itself to its content's intrinsic width, which neither answers.
    final stacked =
        MediaQuery.sizeOf(context).width <
        360 * MediaQuery.textScalerOf(context).scale(1);
    final width = stacked ? 200.0 : 140.0;
    final percent = _percent(context, width);
    final minimum = MinimumMarkupField(
      text: input.minimum,
      onChanged: (t) => onChanged(input.copyWith(minimum: t)),
      formatter: formatter,
      currencyId: currencyId,
      label: context.tr('minimum'),
      width: width,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (stacked) ...[
          percent,
          minimum,
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(child: percent),
              SizedBox(width: InSpacing.md(context)),
              Flexible(child: minimum),
            ],
          ),
        const SizedBox(height: InSpacing.xs),
        Text('$help\n${context.tr('minimum_markup_help')}', style: style),
      ],
    );
  }

  Widget _percent(BuildContext context, double width) => ExpenseMarkupField(
    text: input.percent,
    onChanged: (t) => onChanged(input.copyWith(percent: t)),
    formatter: formatter,
    label: context.tr('markup'),
    width: width,
  );
}

/// The info line under a choice: "Every line keeps its expense, ...".
class ExpenseLinesNote extends StatelessWidget {
  const ExpenseLinesNote({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(top: 1),
          child: Icon(Icons.info_outline, size: 16, color: tokens.ink3),
        ),
        const SizedBox(width: InSpacing.sm),
        Expanded(
          child: Text(text, style: TextStyle(color: tokens.ink3, fontSize: 12)),
        ),
      ],
    );
  }
}

/// The four choices as radios, each with what it does and how many headings
/// it prints: the Add To Invoice dialog's form, and the phone's sheet.
class ExpenseLinesRadioGroup extends StatelessWidget {
  const ExpenseLinesRadioGroup({
    super.key,
    required this.grouping,
    required this.onChanged,
    this.headingCountFor,
  });

  final ExpenseLineGrouping grouping;
  final ValueChanged<ExpenseLineGrouping> onChanged;

  /// Null where the headings aren't known (the names not loaded).
  final int Function(ExpenseLineGrouping grouping)? headingCountFor;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final style = TextStyle(color: tokens.ink3, fontSize: 12);
    // In a narrow window, or at a large text size, the count goes under the
    // help: as the tile's trailing it took the whole width of a phone's
    // dialog at twice the text size, and the tile threw. Decided from the
    // window, not a LayoutBuilder: the dialog asks its content for an
    // intrinsic width, which a LayoutBuilder can't answer.
    final under =
        MediaQuery.sizeOf(context).width < Breakpoints.wide ||
        MediaQuery.textScalerOf(context).scale(1) > 1.5;
    return RadioGroup<ExpenseLineGrouping>(
      groupValue: grouping,
      onChanged: (g) {
        if (g != null) onChanged(g);
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final g in ExpenseLineGrouping.values)
            RadioListTile<ExpenseLineGrouping>(
              key: Key('expense_lines_radio_${g.id}'),
              value: g,
              title: Text(g.label(context)),
              subtitle: switch (headingCountFor) {
                final count? when under => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(g.help(context), style: style),
                    Text(expenseHeadingsText(context, count(g)), style: style),
                  ],
                ),
                _ => Text(g.help(context), style: style),
              },
              secondary: switch (headingCountFor) {
                final count? when !under => Text(
                  expenseHeadingsText(context, count(g)),
                  style: style,
                ),
                _ => null,
              },
            ),
        ],
      ),
    );
  }
}
