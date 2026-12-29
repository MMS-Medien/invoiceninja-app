import 'package:decimal/decimal.dart';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/phone/phone_candidates.dart';

/// The Daily money brief as one plain value (docs/money-brief.md): counts,
/// amounts per currency, rows and an as-of time, for one company on one day.
/// Nothing in it is worded or formatted, so the page, the morning message and
/// (later) a widget's snapshot can each say it their own way.

/// An amount in one currency; `''` is the company's own.
class BriefMoney {
  const BriefMoney(this.amount, [this.currencyId = '']);

  final Decimal amount;
  final String currencyId;

  Map<String, Object?> toJson() => {
    'amount': amount.toString(),
    'currency_id': currencyId,
  };

  @override
  bool operator ==(Object other) =>
      other is BriefMoney &&
      other.amount == amount &&
      other.currencyId == currencyId;

  @override
  int get hashCode => Object.hash(amount, currencyId);

  @override
  String toString() => '$amount[$currencyId]';
}

/// How much a section knows.
enum BriefKnown {
  /// Its module is off, or the user may not see it: not drawn at all.
  off,

  /// Nothing has been loaded: never "none".
  unknown,

  /// Rows are here and more may exist: counts are "at least", no total, and
  /// an empty list says nothing.
  partial,

  /// Every record that belongs here was looked at.
  complete,
}

/// One list of the brief.
class BriefSection<T> {
  const BriefSection({
    this.known = BriefKnown.complete,
    this.rows = const [],
    this.limit = 5,
    this.total,
  });

  static const BriefSection<Never> off = BriefSection(known: BriefKnown.off);

  final BriefKnown known;

  /// Every row the device knows of, in order. [shown] is what fits.
  final List<T> rows;
  final int limit;

  /// The sum of [rows]: null unless the list is [BriefKnown.complete] and in
  /// one currency, and where a sum would mean nothing (quotes).
  final BriefMoney? total;

  int get count => rows.length;
  List<T> get shown => rows.length <= limit ? rows : rows.sublist(0, limit);
  bool get hasMore => rows.length > limit;

  /// Known to hold nothing, which only a complete list can say.
  bool get isKnownEmpty => known == BriefKnown.complete && rows.isEmpty;

  Map<String, Object?> toJson(Object? Function(T row) row) => {
    'known': known.name,
    'count': count,
    if (total != null) 'total': total!.toJson(),
    'rows': [for (final r in shown) row(r)],
  };
}

/// Where a reminder sent from this device stands.
enum BriefSend {
  none,

  /// In the Outbox: "waiting to send".
  queued,

  /// The Outbox could not send it, or can't tell: "Not sent · Review".
  notSent,
}

/// The latest thing known of a late client, as their row says it.
enum BriefFact { emailBounced, notReminded, notOpened, viewed, reminded }

/// One late invoice of a [BriefClientRow].
class BriefInvoice {
  const BriefInvoice({
    required this.id,
    required this.number,
    required this.lateSince,
    required this.daysLate,
    required this.amount,
    this.depositOnly = false,
    this.needsReminder = true,
    this.remindedOn,
    this.nextTemplate = 'reminder1',
    this.userId = '',
    this.assignedUserId = '',
  });

  final String id;
  final String number;

  /// The date that passed: the invoice's own, or its deposit's.
  final Date lateSince;
  final int daysLate;

  /// What is late on it: the deposit alone while only that is.
  final Decimal amount;
  final bool depositOnly;

  /// False while a reminder of it is queued, recent or about to go by itself,
  /// and while it is only just late.
  final bool needsReminder;

  /// Its last reminder since it fell due, whoever sent it; null for none.
  final Date? remindedOn;

  /// The email a reminder of it opens on.
  final String nextTemplate;

  /// For the edit rule (`AuthSession.canEditRecord`); never serialized.
  final String userId;
  final String assignedUserId;

  Map<String, Object?> toJson() => {
    'id': id,
    'number': number,
    'late_since': lateSince.toIso(),
    'amount': amount.toString(),
    if (depositOnly) 'deposit_only': true,
  };
}

/// Why a client who owes is not to be reminded today.
enum BriefWaitReason {
  /// Only just late: a payment may be on its way.
  grace,

  /// A reminder is in the Outbox.
  queued,
  reminded,
  snoozed,

  /// The server sends one by itself within a few days.
  automaticReminder,
}

/// One client with late invoices: to remind, or [waiting].
class BriefClientRow {
  const BriefClientRow({
    required this.clientId,
    required this.clientName,
    required this.invoices,
    required this.amount,
    this.currencyId = '',
    this.weight,
    this.fact = BriefFact.notReminded,
    this.factOn,
    this.remindedOn,
    this.send = BriefSend.none,
    this.credit,
    this.unapplied,
    this.waiting,
    this.backOn,
    this.automaticOn,
    this.remindableSince,
    this.callFirst = false,
    this.phones = const [],
  });

  final String clientId;
  final String clientName;

  /// The late ones, oldest first.
  final List<BriefInvoice> invoices;

  /// What is late across [invoices].
  final Decimal amount;

  /// Null where the device can't tell the client's currency.
  final String? currencyId;

  /// The sum of late amount × days late: what the list is sorted by, so the
  /// largest and longest late come first.
  final Decimal? weight;
  final BriefFact fact;

  /// When [fact] happened, for viewed and reminded.
  final Date? factOn;

  /// Their last reminder since something fell due; null for none.
  final Date? remindedOn;
  final BriefSend send;

  /// The client's unused credit, and payments not applied to anything:
  /// shown, never taken off [amount].
  final Decimal? credit;
  final Decimal? unapplied;

  /// Null for a client to remind.
  final BriefWaitReason? waiting;

  /// The day the client is back among those to remind, if still unpaid; null while a
  /// reminder is queued.
  final Date? backOn;

  /// When the server's own reminder goes out, for
  /// [BriefWaitReason.automaticReminder].
  final Date? automaticOn;

  /// The day they became one to remind: the end of the grace days, of a rest or
  /// of a snooze. Null while [waiting].
  final Date? remindableSince;

  /// Reminded already and still unpaid a month on: a call says more than
  /// another email.
  final bool callFirst;

  /// Their numbers worth dialling, the likeliest first.
  final List<PhoneCandidate> phones;

  BriefInvoice get oldest => invoices.first;

  /// The invoice a reminder goes out about: the oldest not yet covered by one.
  BriefInvoice get toRemind =>
      invoices.firstWhere((i) => i.needsReminder, orElse: () => invoices.first);
  int get daysLate => oldest.daysLate;
  Date get lateSince => oldest.lateSince;

  /// Only deposits are late.
  bool get depositOnly => invoices.every((i) => i.depositOnly);

  /// There is money of theirs to look at before asking for more.
  bool get needsReview => credit != null || unapplied != null;

  BriefMoney? get money =>
      currencyId == null ? null : BriefMoney(amount, currencyId!);

  Map<String, Object?> toJson() => {
    'client_id': clientId,
    'client': clientName,
    'amount': amount.toString(),
    if (currencyId != null) 'currency_id': currencyId,
    'late_since': lateSince.toIso(),
    'invoice_count': invoices.length,
    'invoices': [for (final i in invoices.take(3)) i.toJson()],
    'fact': fact.name,
    if (factOn != null) 'fact_on': factOn!.toIso(),
    if (send != BriefSend.none) 'send': send.name,
    if (credit != null) 'credit': credit.toString(),
    if (unapplied != null) 'unapplied': unapplied.toString(),
    if (waiting != null) 'waiting': waiting!.name,
    if (backOn != null) 'back_on': backOn!.toIso(),
    if (automaticOn != null) 'automatic_on': automaticOn!.toIso(),
  };
}

/// Something falling due: an invoice, or one instalment of it.
class BriefDueRow {
  const BriefDueRow({
    required this.invoiceId,
    required this.number,
    required this.clientId,
    required this.clientName,
    required this.dueOn,
    required this.amount,
    this.currencyId = '',
    this.isDeposit = false,
    this.autoBill = false,
  });

  final String invoiceId;
  final String number;
  final String clientId;
  final String clientName;
  final Date dueOn;
  final Decimal amount;
  final String? currencyId;
  final bool isDeposit;

  /// The server charges it by itself.
  final bool autoBill;

  Map<String, Object?> toJson() => {
    'invoice_id': invoiceId,
    'number': number,
    'client': clientName,
    'due_on': dueOn.toIso(),
    'amount': amount.toString(),
    if (currencyId != null) 'currency_id': currencyId,
    if (isDeposit) 'deposit': true,
    if (autoBill) 'auto_bill': true,
  };
}

/// A sent quote about to stop being valid.
class BriefQuoteRow {
  const BriefQuoteRow({
    required this.quoteId,
    required this.number,
    required this.clientId,
    required this.clientName,
    required this.validUntil,
    required this.daysLeft,
    required this.amount,
    this.currencyId = '',
    this.lastReminder,
    this.send = BriefSend.none,
    this.userId = '',
    this.assignedUserId = '',
  });

  final String quoteId;
  final String number;
  final String clientId;
  final String clientName;
  final Date validUntil;

  /// 0 today, 1 tomorrow.
  final int daysLeft;
  final Decimal amount;
  final String? currencyId;

  /// When this device last sent its reminder.
  final Date? lastReminder;
  final BriefSend send;
  final String userId;
  final String assignedUserId;

  Map<String, Object?> toJson() => {
    'quote_id': quoteId,
    'number': number,
    'client': clientName,
    'valid_until': validUntil.toIso(),
    'amount': amount.toString(),
    if (currencyId != null) 'currency_id': currencyId,
  };
}

/// Work of one client that is done and on no invoice.
class BriefReadyRow {
  const BriefReadyRow({
    required this.clientId,
    required this.clientName,
    this.hours,
    this.taskIds = const [],
    this.expenseIds = const [],
    this.quoteIds = const [],
    this.amounts = const {},
    this.complete = true,
  });

  final String clientId;
  final String clientName;

  /// Billable hours worked, as an invoice line counts them. Null with none.
  final Decimal? hours;
  final List<String> taskIds;
  final List<String> expenseIds;

  /// Approved quotes.
  final List<String> quoteIds;

  /// By currency id, never added across them. Expenses before any markup.
  final Map<String, Decimal> amounts;

  /// False when some of it is in a currency the device can't tell, so
  /// [amounts] leaves it out.
  final bool complete;

  BriefMoney? get money => complete && amounts.length == 1
      ? BriefMoney(amounts.values.single, amounts.keys.single)
      : null;

  Map<String, Object?> toJson() => {
    'client_id': clientId,
    'client': clientName,
    if (hours != null) 'hours': hours.toString(),
    'tasks': taskIds.length,
    'expenses': expenseIds.length,
    'quotes': quoteIds.length,
    if (money != null) ...money!.toJson(),
  };
}

/// A payment recorded, net of what was refunded.
class BriefPaymentRow {
  const BriefPaymentRow({
    required this.paymentId,
    required this.clientId,
    required this.clientName,
    required this.date,
    required this.amount,
    this.currencyId = '',
    this.typeId = '',
  });

  final String paymentId;
  final String clientId;
  final String clientName;
  final Date date;
  final Decimal amount;
  final String? currencyId;
  final String typeId;

  Map<String, Object?> toJson() => {
    'payment_id': paymentId,
    'client': clientName,
    'date': date.toIso(),
    'amount': amount.toString(),
    if (currencyId != null) 'currency_id': currencyId,
  };
}

class MoneyBrief {
  const MoneyBrief({
    required this.companyId,
    required this.day,
    required this.asOf,
    this.remind = const BriefSection(),
    this.waiting = const [],
    this.due = const BriefSection(),
    this.nextDue,
    this.lateInAll,
    this.lateInAllLinks = false,
    this.quotes = const BriefSection(),
    this.quotesSoonDays = 2,
    this.ready = const BriefSection(),
    this.readyDay = false,
    this.recorded = const BriefSection(),
    required this.recordedFrom,
    this.mayRemind = true,
  });

  final String companyId;

  /// The day it is about: days late and "due today" are worked out for it,
  /// not for the day it was built.
  final Date day;

  /// When the invoices and quotes in it were last fetched; null if never.
  final DateTime? asOf;

  /// One row per client, first the one to start with.
  final BriefSection<BriefClientRow> remind;

  /// The clients who owe and are left alone for now, soonest back first.
  final List<BriefClientRow> waiting;

  /// What is late on every late invoice, [waiting] included; null unless they
  /// are all here and in one currency.
  final BriefMoney? lateInAll;

  /// Whether the Past Due list adds up to [lateInAll], so it may open it. A
  /// list shows whole balances of active invoices, so it doesn't where only a
  /// deposit is late or a late invoice is archived.
  final bool lateInAllLinks;

  /// Due from [day] to a week on, soonest first; never an invoice with
  /// something late on it.
  final BriefSection<BriefDueRow> due;

  /// The next thing to fall due, however far off.
  final BriefDueRow? nextDue;
  final BriefSection<BriefQuoteRow> quotes;

  /// How close a quote's last day is before the morning message mentions it.
  final int quotesSoonDays;

  /// Work to invoice, filled only on a [readyDay].
  final BriefSection<BriefReadyRow> ready;
  final bool readyDay;

  /// Payments dated from [recordedFrom] (the last brief day) to yesterday.
  final BriefSection<BriefPaymentRow> recorded;
  final Date recordedFrom;

  /// False without the permission to send emails: no Remind anywhere.
  final bool mayRemind;

  /// The client to start with.
  BriefClientRow? get lead => remind.rows.isEmpty ? null : remind.rows.first;

  /// Quotes the morning message counts.
  List<BriefQuoteRow> get quotesSoon => [
    for (final q in quotes.rows)
      if (q.daysLeft <= quotesSoonDays) q,
  ];

  /// Whether the morning message has anything to say: never to a user who
  /// can't send the reminders it asks for.
  bool get needsAction =>
      mayRemind && (remind.rows.isNotEmpty || quotesSoon.isNotEmpty);

  /// How many invoices are late, [waiting] clients' included.
  int get lateInvoices =>
      [...remind.rows, ...waiting].fold(0, (n, r) => n + r.invoices.length);

  /// What the morning message would be about, one key each: a client from the
  /// day they became one to remind, and a quote about to expire. A key already
  /// told is no news.
  Set<String> get newsKeys => {
    for (final r in remind.rows)
      'c:${r.clientId}@${r.remindableSince?.toIso() ?? ''}',
    for (final q in quotesSoon) 'q:${q.quoteId}',
  };

  /// Whether the page may say that there is no one to remind.
  bool get isQuiet => remind.isKnownEmpty;

  /// Bounded and display-free: at most each section's limit of rows.
  Map<String, Object?> toJson() => {
    'company_id': companyId,
    'day': day.toIso(),
    if (asOf != null) 'as_of': asOf!.millisecondsSinceEpoch,
    'remind': remind.toJson((r) => r.toJson()),
    'waiting': waiting.length,
    if (lateInAll != null) 'late_in_all': lateInAll!.toJson(),
    'due': due.toJson((r) => r.toJson()),
    if (nextDue != null) 'next_due': nextDue!.toJson(),
    'quotes': quotes.toJson((r) => r.toJson()),
    if (readyDay) 'ready': ready.toJson((r) => r.toJson()),
    'recorded': recorded.toJson((r) => r.toJson()),
  };
}

/// [next] in the order of [seen] (client ids), so a refresh in the background
/// never moves a row under the user's finger: rows already on screen keep
/// their order, one that left is dropped, and new ones go after them. An empty
/// [seen] (a page just opened) keeps [next]'s own order.
List<BriefClientRow> keepBriefOrder(
  List<String> seen,
  List<BriefClientRow> next,
) {
  if (seen.isEmpty) return next;
  final byId = {for (final r in next) r.clientId: r};
  return [
    for (final id in seen) ?byId.remove(id),
    for (final r in next)
      if (byId.containsKey(r.clientId)) r,
  ];
}
