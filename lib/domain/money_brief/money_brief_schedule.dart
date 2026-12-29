import 'dart:convert';

import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/money_brief/money_brief.dart';

/// When the morning message goes out, and with what (docs/money-brief.md § The
/// morning message). Pure: `MoneyBriefScheduler` hands the plan to the
/// platform.

/// The user's choices, off until they turn it on.
class MoneyBriefPrefs {
  const MoneyBriefPrefs({
    this.on = false,
    this.minutes = defaultMinutes,
    this.days = workWeek,
    this.showDetails = false,
  });

  /// 8:00 AM.
  static const defaultMinutes = 8 * 60;
  static const workWeek = {1, 2, 3, 4, 5};

  final bool on;

  /// The time, in minutes of the day.
  final int minutes;

  /// `DateTime.monday` … `DateTime.sunday`; never empty.
  final Set<int> days;

  /// Names and amounts in it, for anyone who can see the lock screen.
  final bool showDetails;

  MoneyBriefPrefs copyWith({
    bool? on,
    int? minutes,
    Set<int>? days,
    bool? showDetails,
  }) => MoneyBriefPrefs(
    on: on ?? this.on,
    minutes: minutes ?? this.minutes,
    days: days ?? this.days,
    showDetails: showDetails ?? this.showDetails,
  );

  /// Anything unreadable is the default, which is off: nothing shows that
  /// nobody asked for.
  factory MoneyBriefPrefs.decode(String? raw) {
    final m = _map(raw);
    final minutes = m['minutes'];
    final days = {
      if (m['days'] case final List<Object?> list)
        for (final d in list)
          if (d is int && d >= 1 && d <= 7) d,
    };
    return MoneyBriefPrefs(
      on: m['on'] == true,
      minutes: minutes is int && minutes >= 0 && minutes < 24 * 60
          ? minutes
          : defaultMinutes,
      days: days.isEmpty ? workWeek : days,
      showDetails: m['details'] == true,
    );
  }

  String encode() => jsonEncode({
    'on': on,
    'minutes': minutes,
    'days': days.toList()..sort(),
    'details': showDetails,
  });
}

/// The brief day before [day]: since when payments are news.
Date previousBriefDay(Date day, Set<int> days) {
  for (var back = 1; back <= 7; back++) {
    final d = day.addDays(-back);
    if (days.contains(d.toDateTime().weekday)) return d;
  }
  return day.addDays(-1);
}

/// One message to show at [at].
class BriefMessage {
  const BriefMessage({
    required this.at,
    required this.brief,
    required this.hasNumbers,
  });

  /// Local wall-clock time.
  final DateTime at;

  /// The brief worked out for that day.
  final MoneyBrief brief;

  /// Whether it may count: later days only say that something may be late,
  /// since a payment could have come in by then.
  final bool hasNumbers;

  /// When its numbers were fetched, for a message that shows on a later day.
  DateTime? get asOf {
    final t = brief.asOf?.toLocal();
    if (t == null || Date(t.year, t.month, t.day) == brief.day) return null;
    return t;
  }
}

/// What the user has been told, by company, and what is on its way to them.
class BriefMessageLog {
  const BriefMessageLog({this.told = const {}, this.pending});

  final Map<String, BriefTold> told;

  /// The plan last handed to the platform.
  final ({String companyId, List<BriefTold> messages})? pending;

  /// The messages of [pending] whose time has come counted as told. The
  /// platform showed them, open or closed.
  BriefMessageLog settled(DateTime now) {
    final plan = pending;
    if (plan == null) return this;
    final shown = [
      for (final m in plan.messages)
        if (!m.at.isAfter(now)) m,
    ];
    if (shown.isEmpty) return this;
    return BriefMessageLog(
      told: {...told, plan.companyId: shown.last},
      pending: (
        companyId: plan.companyId,
        messages: plan.messages.sublist(shown.length),
      ),
    );
  }

  /// [brief] was opened: none of it is news any more.
  BriefMessageLog seen(MoneyBrief brief, DateTime now) => BriefMessageLog(
    told: {
      ...told,
      brief.companyId: BriefTold(at: now, keys: brief.newsKeys),
    },
    pending: pending,
  );

  BriefMessageLog planned(String companyId, List<BriefMessage> plan) =>
      BriefMessageLog(
        told: told,
        pending: (
          companyId: companyId,
          messages: [
            for (final m in plan) BriefTold(at: m.at, keys: m.brief.newsKeys),
          ],
        ),
      );

  factory BriefMessageLog.decode(String? raw) {
    final m = _map(raw);
    final told = m['told'];
    final pending = m['pending'];
    return BriefMessageLog(
      told: {
        if (told is Map)
          for (final e in told.entries)
            if (BriefTold._from(e.value) case final t?) '${e.key}': t,
      },
      pending: switch (pending) {
        {'company': final String company, 'messages': final List<Object?> l} =>
          (
            companyId: company,
            messages: [for (final v in l) ?BriefTold._from(v)],
          ),
        _ => null,
      },
    );
  }

  String encode() => jsonEncode({
    'told': {for (final e in told.entries) e.key: e.value._json},
    if (pending case final p?)
      'pending': {
        'company': p.companyId,
        'messages': [for (final m in p.messages) m._json],
      },
  });
}

class BriefTold {
  const BriefTold({required this.at, required this.keys});

  final DateTime at;

  /// `MoneyBrief.newsKeys` at the time.
  final Set<String> keys;

  Map<String, Object?> get _json => {
    'at': at.millisecondsSinceEpoch,
    'keys': keys.toList(),
  };

  static BriefTold? _from(Object? v) => switch (v) {
    {'at': final int at, 'keys': final List<Object?> keys} => BriefTold(
      at: DateTime.fromMillisecondsSinceEpoch(at),
      keys: {for (final k in keys) '$k'},
    ),
    _ => null,
  };
}

/// How many chosen days ahead are planned: after that the figures are too old
/// to speak from, and it stays quiet until the app is opened.
const kBriefDaysAhead = 3;

/// How long old news stays quiet.
const kBriefRepeatDays = 7;

/// The messages from [now] on: one on each of the next [kBriefDaysAhead]
/// chosen days that has something to act on and something new since the last
/// one, or, with nothing new, at most once a week.
List<BriefMessage> planMoneyBrief({
  required MoneyBriefPrefs prefs,
  required BriefTold? told,
  required DateTime now,
  required MoneyBrief Function(Date day) briefFor,
}) {
  if (!prefs.on) return const [];
  final out = <BriefMessage>[];
  var last = told;
  var considered = 0;
  for (var ahead = 0; ahead <= 21 && considered < kBriefDaysAhead; ahead++) {
    // By the calendar, so a clock change moves neither the day nor the time.
    final at = DateTime(
      now.year,
      now.month,
      now.day + ahead,
      prefs.minutes ~/ 60,
      prefs.minutes % 60,
    );
    if (!prefs.days.contains(at.weekday) || !at.isAfter(now)) continue;
    considered++;
    final day = Date(at.year, at.month, at.day);
    final brief = briefFor(day);
    if (!brief.needsAction) continue;
    final keys = brief.newsKeys;
    final isNews =
        last == null ||
        keys.difference(last.keys).isNotEmpty ||
        day.differenceInDays(Date(last.at.year, last.at.month, last.at.day)) >=
            kBriefRepeatDays;
    if (!isNews) continue;
    out.add(BriefMessage(at: at, brief: brief, hasNumbers: considered == 1));
    last = BriefTold(at: at, keys: keys);
  }
  return out;
}

Map<String, Object?> _map(String? raw) {
  if (raw == null || raw.isEmpty) return const {};
  try {
    final m = jsonDecode(raw);
    return m is Map<String, dynamic> ? m : const {};
  } on FormatException {
    return const {};
  }
}
