import 'dart:convert';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/billing/invoice_email_template.dart';

/// What this device remembers for the money brief (docs/money-brief.md): the
/// reminders it sent, since the server doesn't stamp one sent by hand, and
/// the clients put off. Both name the account's records, so both go with a
/// sign-out's data.

/// A reminder the server took from this device.
class SentReminder {
  const SentReminder({required this.template, required this.at});

  final String template;
  final DateTime at;

  Date get day {
    final t = at.toLocal();
    return Date(t.year, t.month, t.day);
  }
}

/// The numbered place of a reminder [template]: 1 to 3, 4 for the endless
/// one, 0 for any other email.
int reminderStep(String template) => switch (template) {
  'reminder1' => 1,
  'reminder2' => 2,
  'reminder3' => 3,
  'reminder_endless' || 'endless_reminder' => 4,
  _ => 0,
};

/// Whether an email of [template] reminds the client, of an invoice or a quote.
bool isReminderTemplate(String template) =>
    reminderStep(template) > 0 || template.startsWith('quote_reminder');

/// The reminders sent from this device, by company and document.
class ReminderSends {
  const ReminderSends(this._byCompany);

  static const empty = ReminderSends({});

  /// company id → `<entity>:<id>` → its last reminder. Ids are hashed with one
  /// salt across tables, so an invoice's can equal a quote's.
  final Map<String, Map<String, SentReminder>> _byCompany;

  static const _keepFor = Duration(days: 180);
  static const _keepAtMost = 500;

  Map<String, SentReminder> forCompany(String companyId) =>
      _byCompany[companyId] ?? const {};

  SentReminder? of(String companyId, String entity, String id) =>
      forCompany(companyId)['$entity:$id'];

  ReminderSends adding({
    required String companyId,
    required String entity,
    required String id,
    required SentReminder sent,
  }) {
    final kept =
        {...forCompany(companyId), '$entity:$id': sent}.entries
            .where((e) => sent.at.difference(e.value.at) < _keepFor)
            .toList()
          ..sort((a, b) => b.value.at.compareTo(a.value.at));
    return ReminderSends({
      ..._byCompany,
      companyId: Map.fromEntries(kept.take(_keepAtMost)),
    });
  }

  factory ReminderSends.decode(String? raw) {
    final out = <String, Map<String, SentReminder>>{};
    for (final MapEntry(key: company, value: docs) in _map(raw).entries) {
      if (docs is! Map) continue;
      out[company] = {
        for (final MapEntry(:key, :value) in docs.entries)
          if (value case {
            'template': final String template,
            'at': final num at,
          })
            '$key': SentReminder(
              template: template,
              at: DateTime.fromMillisecondsSinceEpoch(at.toInt()),
            ),
      };
    }
    return ReminderSends(out);
  }

  String encode() => jsonEncode({
    for (final MapEntry(key: company, value: docs) in _byCompany.entries)
      company: {
        for (final MapEntry(:key, value: s) in docs.entries)
          key: {'template': s.template, 'at': s.at.millisecondsSinceEpoch},
      },
  });
}

/// The clients put off, each until a day, by company.
class BriefSnoozes {
  const BriefSnoozes(this._byCompany);

  static const empty = BriefSnoozes({});

  final Map<String, Map<String, Date>> _byCompany;

  /// The two offered beside picking a date.
  static const choices = [3, 7];

  /// Client id → the day they are back.
  Map<String, Date> forCompany(String companyId) =>
      _byCompany[companyId] ?? const {};

  /// [clientId] left alone until [until]. One that ended over a week before
  /// [today] is forgotten: until then the brief still knows they came back.
  BriefSnoozes until(
    String companyId,
    String clientId,
    Date until, {
    required Date today,
  }) => BriefSnoozes({
    ..._byCompany,
    companyId: {
      for (final e in forCompany(companyId).entries)
        if (today.differenceInDays(e.value) <= 7) e.key: e.value,
      clientId: until,
    },
  });

  /// Back among those to remind now.
  BriefSnoozes without(String companyId, String clientId) => BriefSnoozes({
    ..._byCompany,
    companyId: {...forCompany(companyId)}..remove(clientId),
  });

  /// The ids an offline create gave ([realIds]: temporary → real) replaced,
  /// or this very object when none is held.
  BriefSnoozes rebound(Map<String, String> realIds) {
    if (!_byCompany.values.any((m) => m.keys.any(realIds.containsKey))) {
      return this;
    }
    return BriefSnoozes({
      for (final MapEntry(key: company, value: clients) in _byCompany.entries)
        company: {
          for (final MapEntry(:key, :value) in clients.entries)
            realIds[key] ?? key: value,
        },
    });
  }

  Set<String> get temporaryIds => {
    for (final clients in _byCompany.values)
      for (final id in clients.keys)
        if (id.startsWith('tmp_')) id,
  };

  factory BriefSnoozes.decode(String? raw) => BriefSnoozes({
    for (final MapEntry(key: company, value: clients) in _map(raw).entries)
      if (clients is Map)
        company: {
          for (final MapEntry(:key, :value) in clients.entries)
            if (Date.tryParse('$value') case final day?) '$key': day,
        },
  });

  String encode() => jsonEncode({
    for (final MapEntry(key: company, value: clients) in _byCompany.entries)
      if (clients.isNotEmpty)
        company: {
          for (final MapEntry(:key, :value) in clients.entries)
            key: value.toIso(),
        },
  });
}

/// The template that follows what the server counted ([numberedSent] of the
/// three) and what this device sent last.
String nextBriefTemplate({required int numberedSent, SentReminder? sent}) {
  final here = sent == null ? 0 : reminderStep(sent.template);
  return nextReminderTemplateAfter(here > numberedSent ? here : numberedSent);
}

Map<String, Object?> _map(String? raw) {
  if (raw == null || raw.isEmpty) return const {};
  try {
    final m = jsonDecode(raw);
    return m is Map
        ? {for (final e in m.entries) '${e.key}': e.value}
        : const {};
  } on FormatException {
    return const {};
  }
}
