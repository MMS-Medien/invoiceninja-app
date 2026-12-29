import 'package:drift/drift.dart' show TableUpdateQuery;

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/api/client_api_model.dart';
import 'package:admin/data/models/api/invoice_api_model.dart';
import 'package:admin/data/models/api/payment_api_model.dart';
import 'package:admin/data/models/api/quote_api_model.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/data/models/domain/quote.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/dashboard_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/group_setting_repository.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/repositories/payment_repository.dart';
import 'package:admin/data/repositories/project_repository.dart';
import 'package:admin/data/repositories/quote_repository.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/domain/money_brief/money_brief.dart';
import 'package:admin/domain/money_brief/money_brief_builder.dart';
import 'package:admin/domain/money_brief/money_brief_memory.dart';

/// What of the money this user may see, and do.
class MoneyBriefAccess {
  const MoneyBriefAccess({
    this.invoices = true,
    this.quotes = true,
    this.payments = true,
    this.tasks = true,
    this.expenses = true,
    this.mayRemind = true,
    this.remindersOn = false,
  });

  final bool invoices;
  final bool quotes;
  final bool payments;
  final bool tasks;
  final bool expenses;
  final bool mayRemind;

  /// Whether the server reminds clients by itself.
  final bool remindersOn;
}

/// The money brief's records, read from what is on the device
/// (docs/money-brief.md § Where the figures come from): the entity tables, and
/// the four lists the dashboard keeps, which hold rows the tables may not.
class MoneyBriefRepository {
  MoneyBriefRepository({
    required this.db,
    required this.dashboard,
    required this.invoices,
    required this.quotes,
    required this.payments,
    required this.tasks,
    required this.expenses,
    required this.clients,
    required this.projects,
    required this.groups,
    required this.companies,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final AppDatabase db;
  final DashboardRepository dashboard;
  final InvoiceRepository invoices;
  final QuoteRepository quotes;
  final PaymentRepository payments;
  final TaskRepository tasks;
  final ExpenseRepository expenses;
  final ClientRepository clients;
  final ProjectRepository projects;
  final GroupSettingRepository groups;
  final CompanyRepository companies;
  final DateTime Function() _now;

  /// The most rows read of one kind; a company with more has no totals.
  static const _most = 1000;

  /// Told when anything the brief reads was written.
  Stream<void> get changes => db.tableUpdates(
    TableUpdateQuery.onAllTables([
      db.invoices,
      db.quotes,
      db.payments,
      db.clients,
      db.tasks,
      db.expenses,
      db.outbox,
      db.dashboardCache,
    ]),
  );

  /// Fetches the lists again, the ones older than [maxAge] where given. Throws
  /// what the first to fail threw, after all have ended.
  Future<void> refresh(
    String companyId, {
    required MoneyBriefAccess access,
    Duration? maxAge,
  }) async {
    Object? error;
    StackTrace? trace;
    Future<void> tried(Future<void> job) async {
      try {
        await job;
      } catch (e, st) {
        error ??= e;
        trace ??= st;
      }
    }

    await Future.wait([
      if (access.invoices) ...[
        tried(dashboard.refreshPastDue(companyId, maxAge: maxAge)),
        tried(dashboard.refreshUpcomingInvoices(companyId, maxAge: maxAge)),
      ],
      if (access.quotes)
        tried(dashboard.refreshUpcomingQuotes(companyId, maxAge: maxAge)),
      if (access.payments)
        tried(dashboard.refreshRecentPayments(companyId, maxAge: maxAge)),
    ]);
    if (error != null) Error.throwWithStackTrace(error!, trace!);
  }

  /// The records of [companyId]. [ready] reads the work to invoice too, which
  /// only the page shows.
  Future<MoneyBriefInputs> load(
    String companyId, {
    required MoneyBriefAccess access,
    required ReminderSends Function() sends,
    required BriefSnoozes snoozes,
    bool ready = true,
  }) async {
    final now = _now();
    final today = Date(now.year, now.month, now.day);
    final synced = await db.syncStateDao.fullySynced(companyId: companyId);
    final embedded = <String, Client>{};

    final late = access.invoices
        ? await dashboard.rawList(companyId, DashboardKind.pastDue)
        : null;
    final coming = access.invoices
        ? await dashboard.rawList(companyId, DashboardKind.upcomingInvoices)
        : null;
    final owed = !access.invoices
        ? const BriefSource<Invoice>.off()
        : await _merged(
            _Lists<Invoice>([late, coming], (json) {
              _keepClient(embedded, json);
              return Invoice.fromApi(InvoiceApi.fromJson(json));
            }),
            here: await invoices.owedByDue(companyId: companyId, limit: _most),
            byIds: (ids) => invoices.byIds(companyId: companyId, ids: ids),
            id: (i) => i.id,
            updatedAt: (i) => i.updatedAt,
            isDirty: (i) => i.isDirty,
            synced: synced.contains('invoice'),
          );

    final ending = access.quotes
        ? await dashboard.rawList(companyId, DashboardKind.upcomingQuotes)
        : null;
    final open = !access.quotes
        ? const BriefSource<Quote>.off()
        : await _merged(
            _Lists<Quote>([ending], (json) {
              _keepClient(embedded, json);
              return Quote.fromApi(QuoteApi.fromJson(json));
            }),
            // Three chosen days ahead can be three weeks, and a week more is
            // what the page looks ahead.
            here: await quotes.unanswered(
              companyId: companyId,
              from: today,
              to: today.addDays(31),
            ),
            byIds: (ids) => quotes.byIds(companyId: companyId, ids: ids),
            id: (q) => q.id,
            updatedAt: (q) => q.updatedAt,
            isDirty: (q) => q.isDirty,
            synced: synced.contains('quote'),
          );

    final paid = access.payments
        ? await dashboard.rawList(companyId, DashboardKind.recentPayments)
        : null;
    final received = !access.payments
        ? const BriefSource<Payment>.off()
        : await _merged(
            _Lists<Payment>([paid], (json) {
              _keepClient(embedded, json);
              return Payment.fromApi(PaymentApi.fromJson(json));
            }),
            here: await payments.datedSince(
              companyId: companyId,
              from: today.addDays(-8),
              limit: _most,
            ),
            byIds: (ids) => payments.byIds(companyId: companyId, ids: ids),
            id: (p) => p.id,
            updatedAt: (p) => p.updatedAt,
            isDirty: (p) => p.isDirty,
            synced: synced.contains('payment'),
            // The list is of the newest, so one not on it is only an older one.
            dropsMissing: false,
            date: (p) => p.date,
          );

    BriefSource<T> local<T>(bool may, String entity, List<T> rows) => !may
        ? BriefSource<T>.off()
        : BriefSource(
            rows,
            known: synced.contains(entity) && rows.length < _most
                ? BriefKnown.complete
                : rows.isEmpty
                ? BriefKnown.unknown
                : BriefKnown.partial,
          );
    final work = local<Task>(
      access.tasks,
      'task',
      ready && access.tasks
          ? await tasks.uninvoiced(companyId: companyId, limit: _most)
          : const [],
    );
    final costs = local<Expense>(
      access.expenses,
      'expense',
      ready && access.expenses
          ? await expenses.toInvoice(companyId: companyId, limit: _most)
          : const [],
    );
    final approved = local<Quote>(
      access.quotes,
      'quote',
      ready && access.quotes
          ? await quotes.approvedToInvoice(companyId: companyId, limit: _most)
          : const [],
    );

    final clientIds = {
      ...owed.items.map((i) => i.clientId),
      ...open.items.map((q) => q.clientId),
      ...received.items.map((p) => p.clientId),
      ...work.items.map((t) => t.clientId),
      ...costs.items.map((e) => e.clientId),
      ...approved.items.map((q) => q.clientId),
    }..remove('');
    final byId = {...embedded};
    for (final c in await clients.getByIds(
      companyId: companyId,
      ids: clientIds,
    )) {
      final sent = byId[c.id];
      if (sent == null || c.isDirty || !sent.updatedAt.isAfter(c.updatedAt)) {
        byId[c.id] = c;
      }
    }
    final projectIds = {
      for (final t in work.items)
        if (t.projectId.isNotEmpty) t.projectId,
    };

    // Read before the log of what was sent: a row that leaves in between is
    // in the log or about to be, and the next change reads both again.
    final emails = await db.outboxDao.unsentEmails(companyId: companyId);
    Map<String, BriefSend> sendsOf(String entity) => {
      for (final row in emails)
        if (row.entityType == entity)
          row.entityId: row.state == 'pending' || row.state == 'in_flight'
              ? BriefSend.queued
              : BriefSend.notSent,
    };

    return MoneyBriefInputs(
      companyId: companyId,
      asOf: _oldest([late?.at, coming?.at]),
      now: now,
      company: await companies.get(companyId),
      invoices: owed,
      quotes: open,
      payments: received,
      tasks: work,
      expenses: costs,
      approvedQuotes: approved,
      clients: byId,
      groups: {
        for (final g
            in await groups
                .watchAllIncludingArchived(companyId: companyId)
                .first)
          g.id: g,
      },
      projects: {
        for (final p in await projects.getByIds(
          companyId: companyId,
          ids: projectIds,
        ))
          p.id: p,
      },
      sends: sends().forCompany(companyId),
      snoozes: snoozes.forCompany(companyId),
      invoiceSends: sendsOf('invoice'),
      quoteSends: sendsOf('quote'),
      remindersOn: access.remindersOn,
      mayRemind: access.mayRemind,
    );
  }

  /// [lists] and the rows [here], each record once: this device's copy while it
  /// has an unsynced change or is as new, else the server's.
  ///
  /// Where the lists are whole and [dropsMissing], a row they don't hold is
  /// answered (paid, approved) unless it changed after they were fetched.
  Future<BriefSource<T>> _merged<T>(
    _Lists<T> lists, {
    required List<T> here,
    required Future<List<T>> Function(Set<String> ids) byIds,
    required String Function(T) id,
    required DateTime Function(T) updatedAt,
    required bool Function(T) isDirty,
    required bool synced,
    bool dropsMissing = true,
    Date? Function(T)? date,
  }) async {
    final sent = {for (final r in lists.decoded) id(r): r};
    final local = {
      for (final r in await byIds(sent.keys.toSet())) id(r): r,
      for (final r in here) id(r): r,
    };
    final whole = lists.whole;
    final at = lists.at;
    final out = <T>[
      for (final r in local.values)
        if (sent[id(r)] case final server?)
          isDirty(r) || !updatedAt(server).isAfter(updatedAt(r)) ? r : server
        else if (!(dropsMissing && whole) ||
            isDirty(r) ||
            updatedAt(r).isAfter(at!))
          r,
      for (final MapEntry(:key, :value) in sent.entries)
        if (!local.containsKey(key)) value,
    ];
    final dates = [
      if (date != null)
        for (final r in sent.values) ?date(r),
    ]..sort();
    return BriefSource(
      out,
      known: here.length >= _most
          ? BriefKnown.partial
          : whole || synced
          ? BriefKnown.complete
          : at == null && local.isEmpty
          ? BriefKnown.unknown
          : BriefKnown.partial,
      wholeAfter: dates.isEmpty ? null : dates.first,
    );
  }

  static void _keepClient(Map<String, Client> into, Map<String, dynamic> json) {
    final raw = json['client'];
    if (raw is! Map<String, dynamic>) return;
    final id = raw['id'];
    if (id is String && id.isNotEmpty) {
      into[id] ??= Client.fromApi(ClientApi.fromJson(raw));
    }
  }

  static DateTime? _oldest(List<DateTime?> times) {
    DateTime? first;
    for (final t in times) {
      if (t != null && (first == null || t.isBefore(first))) first = t;
    }
    return first;
  }
}

typedef _RawList = ({List<Map<String, dynamic>> rows, bool whole, DateTime at});

/// The cached lists a kind of record comes from, together.
class _Lists<T> {
  _Lists(this._lists, T Function(Map<String, dynamic> json) decode)
    : decoded = [
        for (final l in _lists)
          for (final row in l?.rows ?? const <Map<String, dynamic>>[])
            decode(row),
      ];

  final List<_RawList?> _lists;
  final List<T> decoded;

  bool get whole => _lists.every((l) => l != null && l.whole);

  DateTime? get at =>
      MoneyBriefRepository._oldest([for (final l in _lists) l?.at]);
}
