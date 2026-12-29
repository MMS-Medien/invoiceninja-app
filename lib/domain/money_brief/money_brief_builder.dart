import 'package:decimal/decimal.dart';

import 'package:admin/data/models/domain/billing/invitation.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/dashboard/dashboard_list_rows.dart'
    show localDayOf;
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/invoice_status.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/domain/quote_status.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/billing/invoice_email_template.dart';
import 'package:admin/domain/expense_invoice_line_item.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/phone/phone_candidates.dart';
import 'package:admin/domain/money_brief/money_brief_memory.dart';
import 'package:admin/domain/payment_status.dart';
import 'package:admin/domain/tasks/billable_hours.dart';
import 'package:admin/domain/tasks/task_rate.dart';

/// Every window and limit of the brief, in one place (docs/money-brief.md).
class MoneyBriefRules {
  const MoneyBriefRules({
    this.remindLimit = 5,
    this.dueLimit = 3,
    this.quoteLimit = 3,
    this.readyLimit = 3,
    this.paymentLimit = 3,
    this.graceDays = 2,
    this.restDays = 7,
    this.automaticWithinDays = 3,
    this.callAfterDays = 30,
    this.dueDays = 7,
    this.quoteDays = 7,
    this.quotesSoonDays = 2,
    this.readyWeekdays = const {DateTime.monday},
    this.readyLastWorkingDays = 3,
  });

  /// The lead and four more.
  final int remindLimit;
  final int dueLimit;
  final int quoteLimit;
  final int readyLimit;
  final int paymentLimit;

  /// How many days late an invoice may be before anyone is reminded of it: a
  /// payment sent on the due date takes that long to arrive.
  final int graceDays;

  /// How long a client is left alone after a reminder, of whichever invoice.
  final int restDays;

  /// How near the server's own reminder has to be for a client to be left
  /// to it.
  final int automaticWithinDays;
  final int callAfterDays;
  final int dueDays;
  final int quoteDays;

  /// How near a quote's last day has to be for the morning message.
  final int quotesSoonDays;

  /// When work to invoice shows: on these weekdays and on the month's last
  /// [readyLastWorkingDays].
  final Set<int> readyWeekdays;
  final int readyLastWorkingDays;

  bool isReadyDay(Date day) =>
      readyWeekdays.contains(day.toDateTime().weekday) ||
      isLastWorkingDay(day, readyLastWorkingDays);
}

/// Whether [day] is one of the last [count] Mondays to Fridays of its month.
bool isLastWorkingDay(Date day, int count) {
  if (_isWeekend(day)) return false;
  var left = 0;
  for (var d = day; d.month == day.month; d = d.addDays(1)) {
    if (!_isWeekend(d)) left++;
  }
  return left <= count;
}

bool _isWeekend(Date day) => day.toDateTime().weekday > DateTime.friday;

/// What the device holds of one kind of record.
class BriefSource<T> {
  const BriefSource(
    this.items, {
    this.known = BriefKnown.complete,
    this.wholeAfter,
  });

  const BriefSource.off()
    : items = const [],
      known = BriefKnown.off,
      wholeAfter = null;

  final List<T> items;
  final BriefKnown known;

  /// For a list fetched newest first, one page of it: everything dated after
  /// this is here, whatever [known] says of the rest.
  final Date? wholeAfter;
}

/// What the brief is worked out from. [asOf] is when the invoices and quotes
/// were last fetched; [now] tells worked time from booked time.
class MoneyBriefInputs {
  const MoneyBriefInputs({
    required this.companyId,
    required this.asOf,
    required this.now,
    this.company,
    this.invoices = const BriefSource([]),
    this.quotes = const BriefSource([]),
    this.payments = const BriefSource([]),
    this.tasks = const BriefSource([]),
    this.expenses = const BriefSource([]),
    this.approvedQuotes = const BriefSource([]),
    this.clients = const {},
    this.groups = const {},
    this.projects = const {},
    this.sends = const {},
    this.snoozes = const {},
    this.invoiceSends = const {},
    this.quoteSends = const {},
    this.remindersOn = false,
    this.mayRemind = true,
  });

  final String companyId;
  final DateTime? asOf;
  final DateTime now;
  final Company? company;
  final BriefSource<Invoice> invoices;

  /// Quotes sent and not answered; [approvedQuotes] are those to invoice.
  final BriefSource<Quote> quotes;
  final BriefSource<Payment> payments;
  final BriefSource<Task> tasks;
  final BriefSource<Expense> expenses;
  final BriefSource<Quote> approvedQuotes;

  final Map<String, Client> clients;
  final Map<String, GroupSetting> groups;
  final Map<String, Project> projects;

  /// The reminders this device sent (`ReminderSends.forCompany`).
  final Map<String, SentReminder> sends;

  /// Client id → the day they are back.
  final Map<String, Date> snoozes;

  /// Emails of a document still in the Outbox, by its id.
  final Map<String, BriefSend> invoiceSends;
  final Map<String, BriefSend> quoteSends;

  /// Whether the server reminds clients by itself, so `next_send_date` means
  /// something.
  final bool remindersOn;
  final bool mayRemind;
}

/// The brief of [inputs] for [day], which may be days after they were
/// fetched: days late, what falls due and who is waiting are worked out for
/// [day]. [recordedFrom] is the last brief day (`previousBriefDay`).
MoneyBrief buildMoneyBrief(
  MoneyBriefInputs inputs, {
  required Date day,
  required Date recordedFrom,
  MoneyBriefRules rules = const MoneyBriefRules(),
}) => _Builder(inputs, day, rules).build(recordedFrom);

/// Why one late invoice needs no reminder on the day, and until when
/// ([until] null while it is queued).
typedef _Cover = ({BriefWaitReason reason, Date? until, Date? on});

class _Builder {
  _Builder(this.inputs, this.day, this.rules)
    : asOfDay = _dayOf(inputs.asOf ?? inputs.now),
      _today = _dayOf(inputs.now);

  final MoneyBriefInputs inputs;
  final Date day;
  final MoneyBriefRules rules;
  final Date asOfDay;

  /// The device's own day, which [day] may be days after.
  final Date _today;

  late final Map<String, List<Invoice>> _openByClient = () {
    final out = <String, List<Invoice>>{};
    for (final i in inputs.invoices.items) {
      if (_isOpen(i) && _isActive(i.clientId)) (out[i.clientId] ??= []).add(i);
    }
    return out;
  }();

  MoneyBrief build(Date recordedFrom) {
    final rows = [
      for (final MapEntry(:key, :value) in _openByClient.entries)
        ?_clientRow(key, value),
    ];
    final remind = [...rows.where((r) => r.waiting == null)];
    final waiting = [...rows.where((r) => r.waiting != null)];
    final byWeight = _oneCurrency(remind.map((r) => r.currencyId)) != null;
    remind.sort((a, b) {
      final weight = byWeight ? b.weight!.compareTo(a.weight!) : 0;
      if (weight != 0) return weight;
      final late = a.lateSince.compareTo(b.lateSince);
      return late != 0
          ? late
          : _byName(a.clientName, a.clientId, b.clientName, b.clientId);
    });
    waiting.sort((a, b) {
      // A queued one has no day yet: it is the most recent thing done.
      if (a.backOn == null || b.backOn == null) {
        if (a.backOn != b.backOn) return a.backOn == null ? -1 : 1;
      } else {
        final back = a.backOn!.compareTo(b.backOn!);
        if (back != 0) return back;
      }
      return _byName(a.clientName, a.clientId, b.clientName, b.clientId);
    });

    final due = _due();
    final lastDue = day.addDays(rules.dueDays);
    final readyDay = rules.isReadyDay(day);
    final invoicesKnown = inputs.invoices.known;
    return MoneyBrief(
      companyId: inputs.companyId,
      day: day,
      asOf: inputs.asOf,
      remind: _section(
        invoicesKnown,
        remind,
        rules.remindLimit,
        (r) => r.money,
      ),
      waiting: waiting,
      lateInAll: _section(invoicesKnown, rows, 0, (r) => r.money).total,
      lateInAllLinks: _listAddsUp(rows),
      due: _section(
        invoicesKnown,
        [
          for (final r in due)
            if (r.dueOn.compareTo(lastDue) <= 0) r,
        ],
        rules.dueLimit,
        (r) => _money(r.amount, r.currencyId),
      ),
      nextDue: due.isEmpty ? null : due.first,
      quotes: _section(
        inputs.quotes.known,
        _expiring(),
        rules.quoteLimit,
        null,
      ),
      quotesSoonDays: rules.quotesSoonDays,
      ready: readyDay ? _ready() : BriefSection(limit: rules.readyLimit),
      readyDay: readyDay,
      recorded: _payments(recordedFrom),
      recordedFrom: recordedFrom,
      mayRemind: inputs.mayRemind,
    );
  }

  // ─── Clients who owe ─────────────────────────────────────────────────

  /// A sent invoice with something left to pay.
  static bool _isOpen(Invoice i) =>
      !i.isDeleted &&
      (i.statusId == InvoiceStatus.sent ||
          i.statusId == InvoiceStatus.partial) &&
      i.balance > Decimal.zero;

  bool _isActive(String clientId) {
    final c = inputs.clients[clientId];
    return c == null || (!c.isDeleted && c.archivedAt == null);
  }

  /// Whether the Past Due list (`invoiceOverdueFilter`: active invoices, whole
  /// balances, either date passed) comes to the same as [rows].
  bool _listAddsUp(List<BriefClientRow> rows) {
    final listed = {
      for (final i in inputs.invoices.items)
        if (_isOpen(i) &&
            i.archivedAt == null &&
            (_isBefore(i.dueDate) || _isBefore(i.partialDueDate)))
          i.id,
    };
    var count = 0;
    for (final i in rows.expand((r) => r.invoices)) {
      if (i.depositOnly || !listed.contains(i.id)) return false;
      count++;
    }
    return count == listed.length;
  }

  BriefClientRow? _clientRow(String clientId, List<Invoice> open) {
    final late =
        [
          for (final i in open)
            if (_lateSince(i) case final since?) (invoice: i, since: since),
        ]..sort((a, b) {
          final since = a.since.compareTo(b.since);
          return since != 0
              ? since
              : a.invoice.number.compareTo(b.invoice.number);
        });
    if (late.isEmpty) return null;

    final client = inputs.clients[clientId];
    final covers = <_Cover>[];
    final uncovered = <Date>[];
    final invoices = <BriefInvoice>[];
    for (final (:invoice, :since) in late) {
      final reminded = _remindedOn(invoice, since);
      final cover = _coverOf(invoice, since, reminded, client);
      // One only just late does not make a client one to remind, nor hides
      // another that is; it speaks for them only when there is nothing else.
      if (cover == null) {
        // Since when it has needed a reminder.
        uncovered.add(
          _latest([
            since.addDays(rules.graceDays + 1),
            reminded?.addDays(rules.restDays),
          ])!,
        );
      } else if (cover.reason != BriefWaitReason.grace) {
        covers.add(cover);
      }
      invoices.add(
        BriefInvoice(
          id: invoice.id,
          number: invoice.number,
          lateSince: since,
          daysLate: day.differenceInDays(since),
          amount: _isBefore(invoice.dueDate)
              ? invoice.balance
              : _deposit(invoice),
          depositOnly: !_isBefore(invoice.dueDate),
          needsReminder: cover == null,
          remindedOn: reminded,
          nextTemplate: nextBriefTemplate(
            numberedSent: invoiceRemindersSent(invoice),
            sent: inputs.sends['invoice:${invoice.id}'],
          ),
          userId: invoice.userId,
          assignedUserId: invoice.assignedUserId,
        ),
      );
    }

    final snoozedUntil = inputs.snoozes[clientId];
    // The client rests, not the invoice: a reminder of any of them, sent or
    // queued, covers them all, unless one did not get through.
    final failed = late.any(
      (l) => inputs.invoiceSends[l.invoice.id] == BriefSend.notSent,
    );
    final queued = covers.any((c) => c.reason == BriefWaitReason.queued);
    final rests = [
      for (final c in covers)
        if (c.reason == BriefWaitReason.reminded) c,
    ];
    final lastReminder = _latest(invoices.map((i) => i.remindedOn));
    final _Cover? wait;
    if (snoozedUntil != null && day.compareTo(snoozedUntil) < 0) {
      wait = (reason: BriefWaitReason.snoozed, until: snoozedUntil, on: null);
    } else if (failed) {
      wait = null;
    } else if (queued) {
      wait = (reason: BriefWaitReason.queued, until: null, on: null);
    } else if (rests.isNotEmpty) {
      // Until the last one is over.
      wait = rests.reduce((a, b) => b.until!.compareTo(a.until!) > 0 ? b : a);
    } else if (uncovered.isNotEmpty) {
      wait = null;
    } else if (covers.isEmpty) {
      wait = (
        reason: BriefWaitReason.grace,
        until: late.first.since.addDays(rules.graceDays + 1),
        on: null,
      );
    } else {
      // Automatic ones, all of them: the first to need another says when.
      wait = covers.reduce((a, b) => b.until!.compareTo(a.until!) < 0 ? b : a);
    }

    Date? viewed;
    for (final (:invoice, since: _) in late) {
      for (final i in invoice.invitations) {
        viewed = _latest([viewed, localDayOf(i.viewedDate)]);
      }
    }
    var reminded = lastReminder;
    if (wait?.reason == BriefWaitReason.reminded) {
      // An automatic one that went out after the data was fetched included.
      reminded = _latest([reminded, wait!.on]);
    }
    final (fact, factOn) = switch ((reminded, viewed)) {
      _ when late.any((l) => l.invoice.hasBouncedInvitation) => (
        BriefFact.emailBounced,
        null,
      ),
      (final r?, final v) when v == null || r.compareTo(v) >= 0 => (
        BriefFact.reminded,
        r,
      ),
      (_, final v?) => (BriefFact.viewed, v),
      _ when late.any((l) => l.invoice.invitations.any((i) => i.hasBeenSent)) =>
        (BriefFact.notOpened, null),
      _ => (BriefFact.notReminded, null),
    };

    final sends = {for (final i in invoices) ?inputs.invoiceSends[i.id]};
    final credit = client?.creditBalance;
    final unapplied = client?.paymentBalance;
    return BriefClientRow(
      clientId: clientId,
      clientName: client?.displayName ?? '',
      phones: client == null ? const [] : clientPhoneCandidates(client),
      invoices: invoices,
      amount: invoices.fold(Decimal.zero, (sum, i) => sum + i.amount),
      currencyId: _currencyOf(clientId),
      weight: invoices.fold(
        Decimal.zero,
        (sum, i) => sum! + i.amount * Decimal.fromInt(i.daysLate),
      ),
      fact: fact,
      factOn: factOn,
      remindedOn: reminded,
      send: sends.contains(BriefSend.notSent)
          ? BriefSend.notSent
          : sends.contains(BriefSend.queued)
          ? BriefSend.queued
          : BriefSend.none,
      credit: credit != null && credit > Decimal.zero ? credit : null,
      unapplied: unapplied != null && unapplied > Decimal.zero
          ? unapplied
          : null,
      waiting: wait?.reason,
      backOn: wait?.until,
      automaticOn: wait?.reason == BriefWaitReason.automaticReminder
          ? wait!.on
          : null,
      remindableSince: wait != null
          ? null
          : _latest([
              uncovered.reduce((a, b) => b.compareTo(a) < 0 ? b : a),
              // One that failed left them to remind, whatever went before it.
              if (!failed) lastReminder?.addDays(rules.restDays),
              snoozedUntil,
            ]),
      callFirst:
          reminded != null &&
          day.differenceInDays(late.first.since) >= rules.callAfterDays,
    );
  }

  /// Since when something on [i] is late on [day]: its own date, or its
  /// deposit's where that passed first. Null when nothing is.
  Date? _lateSince(Invoice i) {
    final due = _isBefore(i.dueDate) ? i.dueDate : null;
    final deposit = _hasDeposit(i) && _isBefore(i.partialDueDate)
        ? i.partialDueDate
        : null;
    if (due == null || deposit == null) return due ?? deposit;
    return deposit.compareTo(due) < 0 ? deposit : due;
  }

  /// The last reminder of [i] since it fell due on [since]: this device's, an
  /// automatic one (all that stamps `reminder_last_sent`), or an email sent by
  /// hand anywhere, which only moves `last_sent_date`.
  Date? _remindedOn(Invoice i, Date since) {
    final own = inputs.sends['invoice:${i.id}'];
    final last = _latest([
      own?.day,
      _sentOn(i.reminderLastSent, own),
      _sentOn(i.lastSentDate, own),
    ]);
    return last != null && last.compareTo(since) > 0 ? last : null;
  }

  /// [server]'s day of an email as a day here. It keeps the UTC one, which in
  /// the Americas is already tomorrow in the evening: that of this device's
  /// [own] send is known, and no other is ever after today.
  Date? _sentOn(Date? server, SentReminder? own) {
    if (server == null) return null;
    if (own != null) {
      final utc = own.at.toUtc();
      if (server == Date(utc.year, utc.month, utc.day)) return own.day;
    }
    return server.compareTo(_today) > 0 ? _today : server;
  }

  _Cover? _coverOf(Invoice i, Date since, Date? reminded, Client? client) {
    switch (inputs.invoiceSends[i.id]) {
      case BriefSend.queued:
        return (reason: BriefWaitReason.queued, until: null, on: null);
      case BriefSend.notSent:
        // Nothing reached them, however recent the last one is.
        return null;
      case BriefSend.none || null:
    }
    if (reminded != null && day.differenceInDays(reminded) < rules.restDays) {
      return (
        reason: BriefWaitReason.reminded,
        until: reminded.addDays(rules.restDays),
        on: reminded,
      );
    }
    if (day.differenceInDays(since) <= rules.graceDays) {
      return (reason: BriefWaitReason.grace, until: null, on: null);
    }
    final automatic = _automaticOn(i, client);
    if (automatic == null) return null;
    return (
      // One due between the fetch and [day] has gone out by then.
      reason: automatic.compareTo(day) < 0
          ? BriefWaitReason.reminded
          : BriefWaitReason.automaticReminder,
      until: automatic.addDays(rules.restDays),
      on: automatic,
    );
  }

  /// The server's next reminder of [i], where it is near enough to leave the
  /// client to it. `next_send_date` was read on [asOfDay]: an older one was
  /// not sent when it should have been, and says nothing.
  Date? _automaticOn(Invoice i, Client? client) {
    final on = i.nextSendDate;
    if (on == null || i.archivedAt != null || !_serverReminds(client)) {
      return null;
    }
    if (on.compareTo(asOfDay.addDays(-1)) < 0) return null;
    if (on.differenceInDays(day) > rules.automaticWithinDays) return null;
    return day.differenceInDays(on) >= rules.restDays ? null : on;
  }

  bool _serverReminds(Client? client) {
    if (!inputs.remindersOn) return false;
    final own =
        client?.settings?['send_reminders'] ??
        inputs.groups[client?.groupSettingsId]?.settings?['send_reminders'];
    return !(own == false || own == 0 || own == '0' || own == 'false');
  }

  // ─── Falling due ─────────────────────────────────────────────────────

  /// Every instalment due from [day] on, soonest first, of invoices with
  /// nothing late.
  List<BriefDueRow> _due() {
    final out = <BriefDueRow>[];
    for (final i in _openByClient.values.expand((l) => l)) {
      if (_lateSince(i) != null) continue;
      final hasDeposit = _hasDeposit(i) && i.partialDueDate != null;
      final deposit = hasDeposit ? _deposit(i) : Decimal.zero;
      BriefDueRow row(Date on, Decimal amount, {bool isDeposit = false}) =>
          BriefDueRow(
            invoiceId: i.id,
            number: i.number,
            clientId: i.clientId,
            clientName: _nameOf(i.clientId),
            dueOn: on,
            amount: amount,
            currencyId: _currencyOf(i.clientId),
            isDeposit: isDeposit,
            autoBill: i.autoBillEnabled,
          );
      if (hasDeposit) out.add(row(i.partialDueDate!, deposit, isDeposit: true));
      final rest = i.balance - deposit;
      if (i.dueDate != null && rest > Decimal.zero) {
        out.add(row(i.dueDate!, rest));
      }
    }
    return out..sort((a, b) {
      final on = a.dueOn.compareTo(b.dueOn);
      return on != 0
          ? on
          : _byName(a.clientName, a.number, b.clientName, b.number);
    });
  }

  // ─── Quotes ──────────────────────────────────────────────────────────

  List<BriefQuoteRow> _expiring() {
    final last = day.addDays(rules.quoteDays);
    return [
      for (final q in inputs.quotes.items)
        if (!q.isDeleted &&
            q.archivedAt == null &&
            q.statusId == QuoteStatus.sent &&
            !q.isConverted &&
            q.dueDate != null &&
            !_isBefore(q.dueDate) &&
            q.dueDate!.compareTo(last) <= 0 &&
            _isActive(q.clientId))
          BriefQuoteRow(
            quoteId: q.id,
            number: q.number,
            clientId: q.clientId,
            clientName: _nameOf(q.clientId),
            validUntil: q.dueDate!,
            daysLeft: q.dueDate!.differenceInDays(day),
            amount: q.amount,
            currencyId: _currencyOf(q.clientId),
            lastReminder: inputs.sends['quote:${q.id}']?.day,
            send: inputs.quoteSends[q.id] ?? BriefSend.none,
            userId: q.userId,
            assignedUserId: q.assignedUserId,
          ),
    ]..sort((a, b) {
      final until = a.validUntil.compareTo(b.validUntil);
      return until != 0
          ? until
          : _byName(a.clientName, a.number, b.clientName, b.number);
    });
  }

  // ─── Ready to invoice ────────────────────────────────────────────────

  BriefSection<BriefReadyRow> _ready() {
    final byClient = <String, _Ready>{};
    _Ready of(String clientId) => byClient[clientId] ??= _Ready();
    final projectsWithWork = <String>{};

    for (final t in inputs.tasks.items) {
      if (t.isDeleted || t.archivedAt != null || t.isInvoiced) continue;
      if (t.isRunning || t.clientId.isEmpty || !_isActive(t.clientId)) continue;
      final seconds = t.billableDuration(inputs.now).inSeconds;
      if (seconds <= 0) continue;
      final client = inputs.clients[t.clientId];
      final rate = resolveTaskRate(
        task: t,
        project: inputs.projects[t.projectId],
        client: client,
        group: inputs.groups[client?.groupSettingsId],
        company: inputs.company,
      );
      if (rate <= Decimal.zero) continue;
      final hours = billableHoursOf(seconds);
      of(t.clientId)
        ..tasks.add(t.id)
        ..hours += hours
        ..add(hours * rate, _currencyOf(t.clientId));
      if (t.projectId.isNotEmpty) projectsWithWork.add(t.projectId);
    }
    for (final e in inputs.expenses.items) {
      if (e.isDeleted || e.archivedAt != null || !e.isPending) continue;
      if (e.clientId.isEmpty || !_isActive(e.clientId)) continue;
      // As its invoice line would cost, tax in, before any markup.
      final cost = expenseInvoiceLineItem(e, invoiceInclusive: true).cost;
      final converted =
          e.invoiceCurrencyId.isNotEmpty && e.foreignAmount > Decimal.zero;
      of(e.clientId)
        ..expenses.add(e.id)
        ..add(cost, _own(converted ? e.invoiceCurrencyId : e.currencyId));
    }
    for (final q in inputs.approvedQuotes.items) {
      if (q.isDeleted || q.archivedAt != null || q.isConverted) continue;
      if (q.statusId != QuoteStatus.approved || !_isActive(q.clientId)) {
        continue;
      }
      final ready = of(q.clientId)..quotes.add(q.id);
      // Its project's time is counted already: the two are the same work.
      if (projectsWithWork.contains(q.projectId)) continue;
      ready.add(q.amount, _currencyOf(q.clientId));
    }

    final rows = [
      for (final MapEntry(key: id, value: r) in byClient.entries)
        BriefReadyRow(
          clientId: id,
          clientName: _nameOf(id),
          hours: r.tasks.isEmpty ? null : r.hours,
          taskIds: r.tasks,
          expenseIds: r.expenses,
          quoteIds: r.quotes,
          amounts: r.amounts,
          complete: r.complete,
        ),
    ];
    final byAmount = _oneCurrency(rows.map((r) => r.money?.currencyId)) != null;
    rows.sort((a, b) {
      final amount = byAmount ? b.money!.amount.compareTo(a.money!.amount) : 0;
      return amount != 0
          ? amount
          : _byName(a.clientName, a.clientId, b.clientName, b.clientId);
    });
    final sources = [
      inputs.tasks.known,
      inputs.expenses.known,
      inputs.approvedQuotes.known,
    ].where((k) => k != BriefKnown.off).toList();
    final known = sources.isEmpty
        ? BriefKnown.off
        : sources.every((k) => k == BriefKnown.complete)
        ? BriefKnown.complete
        : sources.every((k) => k == BriefKnown.unknown)
        ? BriefKnown.unknown
        : BriefKnown.partial;
    return _section(known, rows, rules.readyLimit, (r) => r.money);
  }

  // ─── Payments ────────────────────────────────────────────────────────

  /// Payments dated from [from] to the day before [day], newest first, each
  /// net of its refunds. One still pending is not money yet.
  BriefSection<BriefPaymentRow> _payments(Date from) {
    const received = {
      kPaymentStatusCompleted,
      kPaymentStatusPartiallyRefunded,
      kPaymentStatusRefunded,
    };
    final rows =
        [
          for (final p in inputs.payments.items)
            if (!p.isDeleted &&
                received.contains(p.statusId) &&
                p.date != null &&
                p.date!.compareTo(from) >= 0 &&
                _isBefore(p.date) &&
                p.amount > p.refunded)
              BriefPaymentRow(
                paymentId: p.id,
                clientId: p.clientId,
                clientName: _nameOf(p.clientId),
                date: p.date!,
                amount: p.amount - p.refunded,
                currencyId: p.currencyId.isEmpty
                    ? _currencyOf(p.clientId)
                    : _own(p.currencyId),
                typeId: p.typeId,
              ),
        ]..sort((a, b) {
          final date = b.date.compareTo(a.date);
          return date != 0 ? date : b.amount.compareTo(a.amount);
        });
    final whole = inputs.payments.wholeAfter;
    return _section(
      inputs.payments.known == BriefKnown.partial &&
              whole != null &&
              from.compareTo(whole) > 0
          ? BriefKnown.complete
          : inputs.payments.known,
      rows,
      rules.paymentLimit,
      (r) => _money(r.amount, r.currencyId),
    );
  }

  // ─── Shared ──────────────────────────────────────────────────────────

  bool _isBefore(Date? d) => d != null && d.compareTo(day) < 0;

  static bool _hasDeposit(Invoice i) => i.partial > Decimal.zero;
  static Decimal _deposit(Invoice i) =>
      i.partial < i.balance ? i.partial : i.balance;

  String _nameOf(String clientId) =>
      inputs.clients[clientId]?.displayName ?? '';

  String get _companyCurrency => inputs.company?.settings.currencyId ?? '';

  /// [id] with the company's own as `''`, so the two spellings of one currency
  /// are one.
  String _own(String id) => id == _companyCurrency ? '' : id;

  /// A client's currency: their own, their group's, the company's. Null for a
  /// client this device doesn't hold.
  String? _currencyOf(String clientId) {
    final client = inputs.clients[clientId];
    if (client == null) return null;
    if (client.currencyId.isNotEmpty) return _own(client.currencyId);
    if (client.groupSettingsId.isEmpty) return '';
    final group = inputs.groups[client.groupSettingsId];
    return group == null ? null : _own(group.currencyId ?? '');
  }
}

class _Ready {
  Decimal hours = Decimal.zero;
  final tasks = <String>[];
  final expenses = <String>[];
  final quotes = <String>[];
  final amounts = <String, Decimal>{};
  bool complete = true;

  void add(Decimal amount, String? currencyId) {
    if (currencyId == null) {
      complete = false;
    } else {
      amounts[currencyId] = (amounts[currencyId] ?? Decimal.zero) + amount;
    }
  }
}

BriefMoney? _money(Decimal amount, String? currencyId) =>
    currencyId == null ? null : BriefMoney(amount, currencyId);

/// The one currency of [ids], or null for a mix or one not known.
String? _oneCurrency(Iterable<String?> ids) {
  final all = ids.toSet();
  return all.length == 1 ? all.single : null;
}

BriefSection<T> _section<T>(
  BriefKnown known,
  List<T> rows,
  int limit,
  BriefMoney? Function(T row)? money,
) {
  BriefMoney? total;
  if (money != null && known == BriefKnown.complete && rows.isNotEmpty) {
    final amounts = [for (final r in rows) money(r)];
    final currency = _oneCurrency(amounts.map((m) => m?.currencyId));
    if (currency != null) {
      total = BriefMoney(
        amounts.fold(Decimal.zero, (sum, m) => sum + m!.amount),
        currency,
      );
    }
  }
  return BriefSection(known: known, rows: rows, limit: limit, total: total);
}

Date? _latest(Iterable<Date?> days) {
  Date? last;
  for (final d in days) {
    if (d != null && (last == null || d.compareTo(last) > 0)) last = d;
  }
  return last;
}

int _byName(String a, String aId, String b, String bId) {
  final name = a.toLowerCase().compareTo(b.toLowerCase());
  return name != 0 ? name : aId.compareTo(bId);
}

Date _dayOf(DateTime t) {
  final l = t.toLocal();
  return Date(l.year, l.month, l.day);
}
