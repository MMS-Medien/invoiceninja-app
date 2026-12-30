import 'package:decimal/decimal.dart';
import 'package:flutter/widgets.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/money_brief/money_brief_schedule.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/dashboard/helpers/when_text.dart';
import 'package:admin/utils/formatting.dart';

/// Everything the money brief says, on the page and in its message
/// (docs/money-brief.md § Words). It says "remind", never "chase".
class BriefWords {
  const BriefWords(this.context, this.formatter, this.today);

  final BuildContext context;
  final Formatter? formatter;

  /// The day the words are read on.
  final Date today;

  String tr(String key, [Map<String, String>? params]) =>
      context.tr(key, params);

  /// `Zero` words nothing: a count is only said when there is one.
  /// With [more], there may be some the device doesn't have: `3+`.
  String count(String key, int n, {bool more = false}) => tr(
    n == 1 && !more ? '${key}_one' : '${key}_many',
    {'count': more ? '$n+' : '$n'},
  );

  /// Empty where the currency isn't known: never an amount in the wrong one.
  String money(Decimal amount, String? currencyId) => currencyId == null
      ? ''
      : formatter?.money(amount, clientCurrencyId: currencyId) ?? '';

  /// [money] inside a sentence.
  String moneyIn(BriefMoney m) =>
      ltrValue(context, money(m.amount, m.currencyId));

  /// `today`, `tomorrow`, `yesterday`, a weekday within the week, else a date.
  /// [bare] is for after a word like "since"; otherwise `on Friday`.
  String day(Date day, {bool bare = true}) {
    final away = day.differenceInDays(today);
    switch (away) {
      case 0:
        return tr('today_marker');
      case 1:
        return tr('brief_tomorrow');
      case -1:
        return tr('brief_yesterday');
    }
    final said = away.abs() < 7
        ? formatter?.weekday(day) ?? day.toIso()
        : formatter?.dateShort(day.toIso()) ?? day.toIso();
    final own = ownDirection(context, said);
    return bare ? own : tr('brief_on_day', {'day': own});
  }

  String clock(DateTime at) =>
      formatter?.date(
        at.toUtc().toIso8601String(),
        showDate: false,
        showTime: true,
        showSeconds: false,
      ) ??
      '';

  /// `7:58 AM` today, `yesterday, 6:10 PM` before.
  String moment(DateTime at) {
    final local = at.toLocal();
    final on = Date(local.year, local.month, local.day);
    final time = ltrValue(context, clock(at));
    return on == today ? time : '${day(on)}, $time';
  }

  String toRemind(int n) =>
      n == 0 ? tr('brief_no_one') : count('brief_to_remind', n);

  /// Over the list of [left] clients: who can't send a reminder is not asked
  /// to, and reads how many invoices are late.
  String headline(MoneyBrief b, int left) => b.mayRemind
      ? toRemind(left)
      : tr('past_due_count_label', {
          'count': b.remind.known == BriefKnown.complete
              ? '${b.lateInvoices}'
              : '${b.lateInvoices}+',
        });

  String late(int days) => lateText(context, days);

  /// `0142`, or `2 invoices`.
  String invoices(BriefClientRow r) => r.invoices.length == 1
      ? [
          ltrValue(context, r.oldest.number),
          if (r.depositOnly) tr('deposit'),
        ].where((s) => s.isNotEmpty).join(' · ')
      : tr('switch_count_invoices', {'count': '${r.invoices.length}'});

  String fact(BriefClientRow r) => switch (r.fact) {
    BriefFact.emailBounced => tr('email_bounced'),
    BriefFact.notReminded => tr('brief_not_reminded'),
    BriefFact.notOpened => tr('brief_not_opened'),
    BriefFact.viewed => tr('brief_viewed', {
      'day': day(r.factOn ?? r.lateSince),
    }),
    BriefFact.reminded => tr('brief_reminded_day', {
      'day': day(r.factOn ?? r.lateSince),
    }),
  };

  /// Why [r] waits, and when they are back.
  String waiting(BriefClientRow r) {
    final back = r.backOn;
    return switch (r.waiting) {
      BriefWaitReason.queued => tr('brief_waiting_to_send'),
      BriefWaitReason.grace => [
        late(r.daysLate),
        if (back != null) tr('brief_reminder_from', {'day': day(back)}),
      ].join(' · '),
      BriefWaitReason.snoozed =>
        back == null
            ? tr('snooze')
            : tr('brief_snoozed_until', {'day': day(back)}),
      BriefWaitReason.automaticReminder => tr('brief_automatic', {
        'when': day(r.automaticOn ?? back ?? today, bare: false),
      }),
      _ => [
        if (r.remindedOn case final on?)
          tr('brief_reminded_day', {'day': day(on)}),
        if (back != null) tr('brief_returns', {'day': day(back)}),
      ].join(' · '),
    };
  }

  /// Money of theirs to look at first: `$50.00 of credit to use`.
  String? review(BriefClientRow r) {
    if (r.unapplied case final a?) {
      return tr('brief_unapplied', {
        'amount': ltrValue(context, money(a, r.currencyId ?? '')),
      });
    }
    if (r.credit case final a?) {
      return tr('brief_credit', {
        'amount': ltrValue(context, money(a, r.currencyId ?? '')),
      });
    }
    return null;
  }

  String expires(BriefQuoteRow q) =>
      tr('brief_expires', {'when': day(q.validUntil, bare: false)});

  /// `12.5 hours, 1 expense to invoice`.
  String ready(BriefReadyRow r) {
    // To two decimals, as a project's hours are (invoiceninja/app#277); a
    // figure that rounds to nothing keeps them all.
    var hours = r.hours;
    final rounded = hours?.round(scale: 2);
    if (rounded != Decimal.zero) hours = rounded;
    return tr('brief_to_invoice', {
      'what': [
        if (hours != null)
          hours == Decimal.one
              ? tr('brief_hour_one')
              : tr('brief_hours', {
                  'count': ltrValue(
                    context,
                    formatter?.inputAmount(hours.toDouble()) ?? '$hours',
                  ),
                }),
        if (r.quoteIds.isNotEmpty) count('brief_quotes', r.quoteIds.length),
        if (r.expenseIds.isNotEmpty)
          count('brief_expenses', r.expenseIds.length),
      ].join(', '),
    });
  }

  /// `1 quote expires tomorrow`.
  String? quotesSoon(MoneyBrief b) {
    final soon = b.quotesSoon;
    if (soon.isEmpty) return null;
    final more = b.quotes.known != BriefKnown.complete;
    if (soon.length > 1) {
      return tr('brief_quotes_expire', {
        'count': more ? '${soon.length}+' : '${soon.length}',
      });
    }
    return tr('brief_quote_expires', {
      'when': day(soon.single.validUntil, bare: false),
    });
  }

  /// The morning message. [names]: whoever sees the lock screen may read
  /// them; false says counts only. [company] is said only beside names.
  ({String title, String body}) message(
    BriefMessage m, {
    required bool names,
    String company = '',
  }) {
    final b = m.brief;
    final n = b.remind.count;
    // With a quote alone there is no invoice to speak of; its own words say how
    // old they are.
    if (!m.hasNumbers && n > 0) {
      return (
        title: tr('brief_maybe_late'),
        body: tr('brief_open_for_numbers'),
      );
    }
    final quotes = quotesSoon(b);
    final lead = b.lead;
    final title = n > 0
        ? count(
            'brief_to_remind',
            n,
            more: b.remind.known != BriefKnown.complete,
          )
        : quotes ?? '';
    final asOf = m.asOf;
    final body = [
      if (names && lead != null)
        [
          ownDirection(context, lead.clientName),
          if (lead.money case final money?) moneyIn(money),
          late(lead.daysLate),
        ].join(', '),
      if (n > 0) ?quotes,
      if (asOf != null) tr('brief_as_of', {'time': moment(asOf)}),
    ].map((s) => '$s.').join(' ');
    return (
      title: names && company.isNotEmpty
          ? '${ownDirection(context, company)} · $title'
          : title,
      body: body,
    );
  }
}
