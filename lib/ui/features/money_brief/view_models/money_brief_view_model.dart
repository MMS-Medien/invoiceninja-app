import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

import 'package:admin/app/money_brief_controller.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/money_brief/money_brief.dart';

final _log = Logger('MoneyBriefViewModel');

/// A reminder just sent from the page, held on screen before the next client
/// moves up (docs/money-brief.md § The handover).
enum BriefHandover { sending, queued, reminded }

/// The money brief on screen: what it says, and the order it says it in.
class MoneyBriefViewModel extends ChangeNotifier {
  MoneyBriefViewModel({
    required this.controller,
    Stream<void>? changes,
    this.settle = const Duration(milliseconds: 150),
    this.hold = const Duration(milliseconds: 1100),
    this.sendWait = const Duration(seconds: 3),
    this.notedWait = const Duration(milliseconds: 600),
  }) {
    controller.remembered.addListener(_onChange);
    _sub = (changes ?? controller.repository.changes).listen(
      (_) => _onChange(),
    );
  }

  final MoneyBriefController controller;

  /// Records are written in bursts.
  final Duration settle;

  /// How long "Reminded" stays before the next client moves up.
  final Duration hold;

  /// How long a reminder may take to go before the page says it waits.
  final Duration sendWait;

  /// A reminder that has gone leaves the Outbox a moment before it is noted:
  /// how long that is given before the page takes it that nothing was sent.
  final Duration notedWait;

  /// A list fetched within this is as good as a new one.
  static const _fresh = Duration(minutes: 5);

  StreamSubscription<void>? _sub;
  Timer? _settling;
  Timer? _holding;
  bool _disposed = false;

  MoneyBrief? _brief;
  MoneyBrief? get brief => _brief;

  bool _refreshing = false;
  bool get refreshing => _refreshing;

  /// The last refresh did not get through.
  bool _failed = false;
  bool get failed => _failed;

  /// Nothing was ever fetched, and nothing can be said.
  bool get nothingYet => _brief == null || _brief!.remind.known == _unknown;
  static const _unknown = BriefKnown.unknown;

  /// The clients on screen, in the order they are in.
  List<BriefClientRow> _rows = const [];
  List<BriefClientRow> get rows => _rows;
  BriefClientRow? get lead => _rows.isEmpty ? null : _rows.first;

  /// How many are left to remind: the one just reminded is not.
  int get left => _brief?.remind.count ?? 0;

  /// Order anew at the next build of the list, not as it was.
  bool _reorder = true;

  /// A finger is down, or a menu open: nothing may move under it.
  int _touches = 0;
  void touch({required bool down}) =>
      _touches = down ? _touches + 1 : (_touches > 0 ? _touches - 1 : 0);

  BriefHandover? _handover;
  BriefHandover? get handover => _handover;

  /// The one the user went to remind, until it is known how that went.
  BriefClientRow? _reminding;
  DateTime? _since;
  bool _askedTwice = false;

  /// The last client reminded in this visit, and how: said over the list.
  ({String name, bool queued})? _done;
  ({String name, bool queued})? get done => _done;

  /// Told when the next client has moved up, to say so aloud.
  VoidCallback? onHandedOver;

  /// Counts of today, for the end of the list.
  int get remindedToday {
    final b = _brief;
    if (b == null) return 0;
    return b.waiting
        .where(
          (r) => r.waiting == BriefWaitReason.reminded && r.remindedOn == b.day,
        )
        .length;
  }

  int get queued =>
      _brief?.waiting
          .where((r) => r.waiting == BriefWaitReason.queued)
          .length ??
      0;

  /// The page was opened, or the user came back to it: a new order, and the
  /// lists again if they are old.
  Future<void> show() async {
    _reorder = _reminding == null;
    await _load();
    if (_disposed) return;
    _watchReminding();
    await refresh(maxAge: _fresh);
  }

  Future<void> refresh({Duration? maxAge}) async {
    if (_refreshing || _disposed) return;
    _refreshing = true;
    notifyListeners();
    var ok = true;
    try {
      await controller.refresh(maxAge: maxAge);
    } catch (e) {
      ok = false;
      _log.info('The money brief was not refreshed: $e');
    }
    if (_disposed) return;
    _failed = !ok;
    _refreshing = false;
    // The one moment the order may change by itself, and not under a finger.
    if (ok && _touches == 0 && _reminding == null) _reorder = true;
    await _load();
  }

  void _onChange() {
    _settling?.cancel();
    _settling = Timer(settle, () => unawaited(_load()));
  }

  int _turn = 0;
  Future<void> _load() async {
    final turn = ++_turn;
    try {
      final inputs = await controller.load();
      if (_disposed || turn != _turn) return;
      if (inputs != null) _take(controller.build(inputs));
    } catch (e, st) {
      _log.warning('The money brief was not worked out', e, st);
    }
    if (!_disposed) notifyListeners();
  }

  void _take(MoneyBrief next) {
    _brief = next;
    final kept = _reorder
        ? next.remind.rows
        : keepBriefOrder([for (final r in _rows) r.clientId], next.remind.rows);
    _reorder = false;
    final reminding = _reminding;
    if (reminding == null) {
      _rows = kept;
      return;
    }
    // Stays where it was until the handover is over.
    _rows = [
      reminding,
      for (final r in kept)
        if (r.clientId != reminding.clientId) r,
    ];
    _watchReminding();
  }

  /// The user is off to remind [row]: it leads until it is known how it went.
  void startReminding(BriefClientRow row) {
    _holding?.cancel();
    _holding = null;
    _reminding = row;
    _away = false;
    _since = null;
    _askedTwice = false;
    _done = null;
    _handover = null;
  }

  /// It came to nothing before the email opened: paid meanwhile, say.
  void stopReminding() {
    if (_reminding == null) return;
    _reminding = null;
    _rows = keepBriefOrder([
      for (final r in _rows) r.clientId,
    ], _brief?.remind.rows ?? const []);
    if (!_disposed) notifyListeners();
  }

  /// What became of the reminder the user went to send. Called on return, and
  /// on every change after it.
  void _watchReminding() {
    final row = _reminding;
    final b = _brief;
    if (row == null || b == null || !_onStage || !_away) return;
    BriefClientRow? find(List<BriefClientRow> rows) {
      for (final r in rows) {
        if (r.clientId == row.clientId) return r;
      }
      return null;
    }

    final now = find(b.waiting) ?? find(b.remind.rows);
    if (now?.send == BriefSend.queued) {
      _since ??= DateTime.now();
      final left = sendWait - DateTime.now().difference(_since!);
      if (left > Duration.zero) {
        _handover = BriefHandover.sending;
        _holding ??= Timer(left, () {
          _holding = null;
          _watchReminding();
        });
        notifyListeners();
        return;
      }
      _finish(row, queued: true);
      return;
    }
    // Only a send that was seen counts: one that was queued and is gone from
    // the Outbox, noted yet or not, or a reminder there wasn't when the user
    // left. Waiting says nothing: they may have been waiting before.
    final failed = now?.send == BriefSend.notSent;
    if (!failed && (_since != null || _remindedSince(row, now))) {
      return _finish(row, queued: false);
    }
    if (!failed && !_askedTwice) {
      _holding ??= Timer(notedWait, () {
        _holding = null;
        _askedTwice = true;
        unawaited(_load());
      });
      return;
    }
    // Not sent, or the email was closed: nothing happened.
    _reminding = null;
    _handover = null;
    _rows = keepBriefOrder([for (final r in _rows) r.clientId], b.remind.rows);
    notifyListeners();
  }

  /// Whether one of the invoices late in [before] was reminded since.
  static bool _remindedSince(BriefClientRow before, BriefClientRow? now) {
    final then = {for (final i in before.invoices) i.id: i.remindedOn};
    return now != null &&
        now.invoices.any(
          (i) =>
              i.remindedOn != null &&
              then.containsKey(i.id) &&
              i.remindedOn != then[i.id],
        );
  }

  void _finish(BriefClientRow row, {required bool queued}) {
    if (_handover == BriefHandover.reminded ||
        _handover == BriefHandover.queued) {
      return;
    }
    _holding?.cancel();
    _handover = queued ? BriefHandover.queued : BriefHandover.reminded;
    notifyListeners();
    _holding = Timer(hold, () {
      _holding = null;
      _reminding = null;
      _handover = null;
      _done = (name: row.clientName, queued: queued);
      _rows = keepBriefOrder([
        for (final r in _rows)
          if (r.clientId != row.clientId) r.clientId,
      ], _brief?.remind.rows ?? const []);
      notifyListeners();
      onHandedOver?.call();
    });
  }

  /// Off the screen nothing is handed over: the user would miss it.
  bool _onStage = true;

  /// The email was opened: what happened to it can be asked.
  bool _away = false;
  void onStage(bool value) {
    _onStage = value;
    if (!value) _away = true;
  }

  Future<void> snooze(BriefClientRow row, Date? until) =>
      controller.snooze(row.clientId, until);

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    _settling?.cancel();
    _holding?.cancel();
    controller.remembered.removeListener(_onChange);
    super.dispose();
  }
}
