import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/payment_api_model.dart';
import 'package:admin/data/models/api/quote_api_model.dart';
import 'package:admin/data/models/api/task_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/money_brief/money_brief_builder.dart';
import 'package:admin/domain/money_brief/money_brief_memory.dart';

/// Monday, December 28, 2026: the design's own morning.
const monday = Date(2026, 12, 28);
final noon = DateTime.utc(2026, 12, 28, 12);

Date ago(int days) => monday.addDays(-days);
Date ahead(int days) => monday.addDays(days);

Client client(String id, {String? name, Map<String, dynamic>? more}) =>
    Client.fromApi(
      ClientApi.fromJson({
        'id': id,
        'name': name ?? id,
        'display_name': name ?? id,
        ...?more,
      }),
    );

Invoice invoice(
  String id, {
  String clientId = 'harbor',
  num balance = 100,
  Date? due,
  num deposit = 0,
  Date? depositDue,
  String status = '2',
  Map<String, dynamic>? more,
}) => Invoice.fromApi(
  InvoiceApi.fromJson({
    'id': id,
    'number': id,
    'client_id': clientId,
    'amount': balance,
    'balance': balance,
    'status_id': status,
    'due_date': due?.toIso() ?? '',
    'partial': deposit,
    'partial_due_date': depositDue?.toIso() ?? '',
    ...?more,
  }),
);

Quote quote(
  String id, {
  String clientId = 'harbor',
  num amount = 100,
  Date? until,
  String status = '2',
  Map<String, dynamic>? more,
}) => Quote.fromApi(
  QuoteApi.fromJson({
    'id': id,
    'number': id,
    'client_id': clientId,
    'amount': amount,
    'status_id': status,
    'due_date': until?.toIso() ?? '',
    ...?more,
  }),
);

Payment payment(
  String id, {
  String clientId = 'harbor',
  num amount = 100,
  num refunded = 0,
  Date? date,
  String status = '4',
  Map<String, dynamic>? more,
}) => Payment.fromApi(
  PaymentApi.fromJson({
    'id': id,
    'client_id': clientId,
    'amount': amount,
    'refunded': refunded,
    'status_id': status,
    'date': date?.toIso() ?? '',
    ...?more,
  }),
);

/// Two and a half hours at [rate], worked on the day before.
Task task(
  String id, {
  String clientId = 'harbor',
  num rate = 100,
  String? log,
  Map<String, dynamic>? more,
}) {
  final start = noon.subtract(const Duration(days: 1)).millisecondsSinceEpoch;
  final s = start ~/ 1000;
  return Task.fromApi(
    TaskApi.fromJson({
      'id': id,
      'client_id': clientId,
      'rate': rate,
      'time_log': log ?? '[[$s,${s + 9000},"",true]]',
      ...?more,
    }),
  );
}

Expense expense(
  String id, {
  String clientId = 'harbor',
  num amount = 40,
  bool toInvoice = true,
  Map<String, dynamic>? more,
}) => Expense.fromApi(
  ExpenseApi.fromJson({
    'id': id,
    'client_id': clientId,
    'amount': amount,
    'should_be_invoiced': toInvoice,
    ...?more,
  }),
);

/// The brief of these records, fetched at noon, for [day].
MoneyBrief briefOf({
  List<Invoice> invoices = const [],
  List<Quote> quotes = const [],
  List<Payment> payments = const [],
  List<Task> tasks = const [],
  List<Expense> expenses = const [],
  List<Quote> approved = const [],
  List<Client>? clients,
  MoneyBriefInputs Function(MoneyBriefInputs i)? change,
  Date day = monday,
  Date? recordedFrom,
}) {
  final ids = {
    ...invoices.map((i) => i.clientId),
    ...quotes.map((q) => q.clientId),
    ...payments.map((p) => p.clientId),
    ...tasks.map((t) => t.clientId),
    ...expenses.map((e) => e.clientId),
    ...approved.map((q) => q.clientId),
  };
  final byId = {for (final c in clients ?? const <Client>[]) c.id: c};
  final inputs = MoneyBriefInputs(
    companyId: 'co',
    asOf: noon,
    now: noon,
    invoices: BriefSource(invoices),
    quotes: BriefSource(quotes),
    payments: BriefSource(payments),
    tasks: BriefSource(tasks),
    expenses: BriefSource(expenses),
    approvedQuotes: BriefSource(approved),
    clients: {
      for (final id in ids) id: byId[id] ?? client(id),
      for (final c in byId.values) c.id: c,
    },
  );
  return buildMoneyBrief(
    change?.call(inputs) ?? inputs,
    day: day,
    recordedFrom: recordedFrom ?? day.addDays(-3),
  );
}

extension InputsWith on MoneyBriefInputs {
  MoneyBriefInputs having({
    BriefSource<Invoice>? invoices,
    BriefSource<Payment>? payments,
    Map<String, Client>? clients,
    Map<String, SentReminder>? sends,
    Map<String, Date>? snoozes,
    Map<String, BriefSend>? invoiceSends,
    bool? remindersOn,
  }) => MoneyBriefInputs(
    companyId: companyId,
    asOf: asOf,
    now: now,
    company: company,
    invoices: invoices ?? this.invoices,
    quotes: quotes,
    payments: payments ?? this.payments,
    tasks: tasks,
    expenses: expenses,
    approvedQuotes: approvedQuotes,
    clients: clients ?? this.clients,
    groups: groups,
    projects: projects,
    sends: sends ?? this.sends,
    snoozes: snoozes ?? this.snoozes,
    invoiceSends: invoiceSends ?? this.invoiceSends,
    quoteSends: quoteSends,
    remindersOn: remindersOn ?? this.remindersOn,
    mayRemind: mayRemind,
  );
}
