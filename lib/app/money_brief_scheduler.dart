import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/app/money_brief_controller.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/domain/money_brief/money_brief_schedule.dart';

final _log = Logger('MoneyBriefScheduler');

/// The words of a message, worked out before it is handed over: the app is not
/// running when it shows.
typedef BriefMessageWords = ({String title, String body});

/// Keeps the morning messages planned (docs/money-brief.md § The morning
/// message): every change to the choices, the session or the records replaces
/// all of them, and a session's end takes them away.
///
/// A gate of its own, not the reminders' `kRemindersShipped`: it has no
/// buttons, which are what that one waits for.
class MoneyBriefScheduler {
  MoneyBriefScheduler({
    required this.controller,
    required this.notifications,
    required ValueListenable<AuthSession?> session,
    required Listenable alsoOn,
    required this.wordsOf,
    required this.start,
    Stream<void>? dataChanges,
    this.settle = const Duration(seconds: 3),
    DateTime Function()? now,
  }) : _session = session,
       _alsoOn = alsoOn,
       _dataChanges = dataChanges,
       _now = now ?? DateTime.now;

  final MoneyBriefController controller;
  final LocalNotifications notifications;
  final ValueListenable<AuthSession?> _session;

  /// What the words go by besides the choices: the language, App Lock.
  final Listenable _alsoOn;
  final Stream<void>? _dataChanges;
  final Future<BriefMessageWords> Function(BriefMessage message) wordsOf;

  /// Starts the platform side, which reads the localized strings.
  final Future<void> Function() start;

  /// Records are written in bursts; one plan answers a burst.
  final Duration settle;
  final DateTime Function() _now;

  /// One id for each day planned.
  static const ids = [7111, 7112, 7113];
  static const payloadPrefix = 'money_brief:';

  /// Every platform a notification needs no user's gesture on.
  static bool get offered => !kIsWeb;

  StreamSubscription<void>? _sub;
  Timer? _timer;
  bool _attached = false;
  bool _wasOn = false;

  /// A plan worked out for an earlier session or an earlier choice is void.
  int _turn = 0;
  Future<void> _tail = Future.value();

  @visibleForTesting
  Future<void> get idle => _tail;

  void attach() {
    if (_attached || !offered) return;
    _attached = true;
    controller.choices.addListener(_onChange);
    controller.remembered.addListener(_onChange);
    controller.messages.addListener(_onChange);
    _session.addListener(_onChange);
    _alsoOn.addListener(_onChange);
    _sub = (_dataChanges ?? controller.repository.changes).listen((_) {
      if (controller.prefs.on) _later();
    });
    if (controller.prefs.on) _onChange();
  }

  void dispose() {
    if (!_attached) return;
    _attached = false;
    _timer?.cancel();
    _sub?.cancel();
    controller.choices.removeListener(_onChange);
    controller.remembered.removeListener(_onChange);
    controller.messages.removeListener(_onChange);
    _session.removeListener(_onChange);
    _alsoOn.removeListener(_onChange);
  }

  bool _writing = false;

  void _onChange() {
    if (_writing) return;
    if (!controller.prefs.on && !_wasOn) return;
    unawaited(replan());
  }

  void _later() {
    _timer ??= Timer(settle, () {
      _timer = null;
      unawaited(replan());
    });
  }

  /// Plans again from what is on the device now. One at a time, the last
  /// asked for winning.
  Future<void> replan() {
    final turn = ++_turn;
    return _tail = _tail.then((_) async {
      if (turn != _turn) return;
      try {
        await _replan(turn);
      } catch (e, st) {
        _log.warning('The morning messages were not planned', e, st);
      }
    });
  }

  Future<void> _replan(int turn) async {
    final prefs = controller.prefs;
    if (!prefs.on || _session.value == null) {
      if (_wasOn) await _cancel();
      _wasOn = false;
      return;
    }
    final now = _now();
    var log = BriefMessageLog.decode(controller.messages.value).settled(now);
    // Read before anything is cancelled: a plan is replaced, never missing.
    final inputs = await controller.load(ready: false);
    if (turn != _turn) return;
    final plan = inputs == null
        ? const <BriefMessage>[]
        : planMoneyBrief(
            prefs: prefs,
            told: log.told[inputs.companyId],
            now: now,
            briefFor: (day) => controller.build(inputs, day: day),
          );
    await start();
    if (turn != _turn) return;
    _wasOn = true;
    for (var i = 0; i < ids.length; i++) {
      if (i >= plan.length) {
        await notifications.cancel(ids[i]);
        continue;
      }
      final message = plan[i];
      final words = await wordsOf(message);
      if (turn != _turn) return;
      await notifications.schedule(
        id: ids[i],
        at: message.at,
        title: words.title,
        body: words.body,
        payload: '$payloadPrefix${message.brief.companyId}',
        channel: LocalNotificationChannel.moneyBrief,
      );
      // Signed out meanwhile: what was just handed over goes with the rest.
      if (turn != _turn) return;
    }
    if (inputs != null) log = log.planned(inputs.companyId, plan);
    _writing = true;
    try {
      await controller.messages.set(log.encode());
    } finally {
      _writing = false;
    }
  }

  Future<void> _cancel() async {
    await start();
    for (final id in ids) {
      await notifications.cancel(id);
    }
  }

  /// Takes every message away: a session's end, whatever ended it. The names
  /// in them are the outgoing user's.
  Future<void> endSession() async {
    if (!_attached || (!_wasOn && !controller.prefs.on)) return;
    _turn++;
    _timer?.cancel();
    _timer = null;
    await _tail;
    await _cancel();
    _wasOn = false;
  }
}
