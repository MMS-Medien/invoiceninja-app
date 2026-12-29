// The four lists the money brief reads, as the server sends them. Days are
// counted from today: the page reads the real clock.

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/models/value/date.dart';

import '../../../_support/record_screen_harness.dart';

typedef Json = Map<String, dynamic>;

String day(int fromToday) => Date.today().addDays(fromToday).toIso();

int secondsAgo({int days = 0}) =>
    DateTime.now().subtract(Duration(days: days)).millisecondsSinceEpoch ~/
    1000;

Json clientJson(
  String id,
  String name, {
  String phone = '',
  num credit = 0,
  num unapplied = 0,
  String currencyId = '1',
}) => {
  'id': id,
  'name': name,
  'display_name': name,
  'credit_balance': credit,
  'payment_balance': unapplied,
  'phone': phone,
  'settings': {'currency_id': currencyId},
  'contacts': [
    {
      'id': '${id}c',
      'first_name': 'Sam',
      'email': 'sam@example.com',
      'phone': phone,
      'is_primary': true,
      'send_email': true,
    },
  ],
};

/// [due] days from today; below zero is late.
Json invoiceJson(
  String number,
  Json client, {
  required num amount,
  required int due,
  Json? more,
}) => {
  'id': 'i$number',
  'number': number,
  'client_id': client['id'],
  'client': client,
  'amount': amount,
  'balance': amount,
  'status_id': '2',
  'date': day(due - 14),
  'due_date': day(due),
  'last_sent_date': day(due - 14),
  'updated_at': secondsAgo(days: 1),
  'invitations': [
    {
      'id': 'v$number',
      'client_contact_id': '${client['id']}c',
      'key': 'k$number',
      'sent_date': day(due - 14),
    },
  ],
  ...?more,
};

Json quoteJson(
  String number,
  Json client, {
  required num amount,
  required int until,
}) => {
  'id': 'q$number',
  'number': number,
  'client_id': client['id'],
  'client': client,
  'amount': amount,
  'status_id': '2',
  'date': day(until - 30),
  'due_date': day(until),
  'updated_at': secondsAgo(days: 1),
};

Json paymentJson(String id, Json client, {required num amount, int on = -1}) =>
    {
      'id': id,
      'number': id,
      'client_id': client['id'],
      'client': client,
      'amount': amount,
      'applied': amount,
      'refunded': 0,
      'status_id': '4',
      'type_id': '1',
      'currency_id': '1',
      'date': day(on),
      'updated_at': secondsAgo(days: 1),
    };

final harbor = clientJson('harbor', 'Harbor Coffee', phone: '555-0100');
final lakeside = clientJson('lakeside', 'Lakeside Dental');
final pine = clientJson('pine', 'Pine & Co');
final birch = clientJson('birch', 'Birchwood Homes');
final oak = clientJson('oak', 'Oak Street Yoga');

/// Marked as sent, never emailed.
const Json unsent = {'last_sent_date': '', 'invitations': <Json>[]};

/// The company's dollar: its own currency, as every real company has.
const Json briefSettings = {'currency_id': '1'};

class BriefServer {
  List<Json> late = [];
  List<Json> upcoming = [];
  List<Json> quotes = [];
  List<Json> payments = [];

  /// Answers every request with an error.
  bool down = false;
  final List<http.BaseRequest> asked = [];

  /// Run before a request is answered; what it returns is the answer.
  http.Response? Function(http.Request request)? answer;

  late final http.Client client = MockClient((r) async {
    asked.add(r);
    if (down) return http.Response('{"message":"Down"}', 503);
    final own = answer?.call(r);
    if (own != null) return own;
    final q = r.url.queryParameters;
    final path = r.url.path;
    if (q['overdue'] == 'true') return listOf(late);
    if (q['upcoming'] == 'true') return listOf(upcoming);
    if (path.endsWith('/quotes')) return listOf(quotes);
    if (path.endsWith('/payments')) return listOf(payments);
    for (final i in [...late, ...upcoming]) {
      if (path.endsWith('/invoices/${i['id']}')) return jsonOk({'data': i});
    }
    // Not an empty answer: it would be taken for an empty catalog.
    return http.Response('{"message":"Not found"}', 404);
  });
}

http.Response listOf(List<Json> rows, {int? total}) => jsonOk({
  'data': rows,
  'meta': {
    'pagination': {'total': total ?? rows.length},
  },
});

/// The morning of the design: three clients to remind, and a day of the rest.
BriefServer designMorning() => BriefServer()
  ..late = [
    invoiceJson('0142', harbor, amount: 2400, due: -18, more: unsent),
    invoiceJson(
      '0151',
      lakeside,
      amount: 800,
      due: -11,
      more: {'reminder1_sent': day(-10), 'reminder_last_sent': day(-10)},
    ),
    invoiceJson('0157', lakeside, amount: 500, due: -4),
    invoiceJson('0160', pine, amount: 480, due: -5),
    invoiceJson('0163', birch, amount: 385, due: -2),
  ]
  ..upcoming = [
    invoiceJson('0166', oak, amount: 220, due: 1),
    invoiceJson('0167', pine, amount: 1100, due: 3),
  ]
  ..quotes = [quoteJson('0031', oak, amount: 950, until: 1)]
  ..payments = [paymentJson('p1', lakeside, amount: 1240)];
