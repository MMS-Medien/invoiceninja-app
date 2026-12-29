import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/arrival_gate.dart';
import 'package:admin/app/entity_links.dart' show kMoneyBriefRoute;
import 'package:admin/app/money_brief_scheduler.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/domain/money_brief/money_brief_schedule.dart';
import 'package:admin/ui/features/money_brief/brief_words.dart';
import 'package:admin/ui/features/shell/widgets/switch_company_guarded.dart';
import 'package:admin/ui/features/tasks/widgets/reminder_host.dart'
    show startTrackingNotifications;

/// Keeps the daily money brief's messages planned while somebody is signed
/// in, and opens the brief when one is tapped (docs/money-brief.md § The
/// morning message). Mounted once, around the shell.
class MoneyBriefHost extends StatefulWidget {
  const MoneyBriefHost({super.key, required this.child});

  final Widget child;

  @override
  State<MoneyBriefHost> createState() => _MoneyBriefHostState();
}

class _MoneyBriefHostState extends State<MoneyBriefHost> {
  late final Services _services = context.read<Services>();
  late final MoneyBriefScheduler _scheduler = MoneyBriefScheduler(
    controller: _services.moneyBrief,
    notifications: _services.localNotifications,
    session: _services.auth.session,
    alsoOn: Listenable.merge([_services.locale, _services.companyLabels]),
    wordsOf: _wordsOf,
    start: _start,
  );
  StreamSubscription<LocalNotificationResponse>? _responses;

  /// The shell is mounted under the lock too, and moving it there would move
  /// the app the user left.
  late final ArrivalGate _gate = ArrivalGate(
    session: _services.auth.session,
    credentials: _services.auth.credentials,
    requiresBiometricUnlock: _services.auth.appLocked,
  );

  @override
  void initState() {
    super.initState();
    _responses = _services.localNotifications.responses.listen(_onResponse);
    // After the first frame: the words read the localized strings.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _services.moneyBriefScheduler = _scheduler..attach();
      // A tap that opened the app is told of once they are started; for a
      // user who asked for none nothing touches notifications.
      if (_services.moneyBrief.prefs.on) unawaited(_start());
    });
  }

  @override
  void dispose() {
    _gate.cancel();
    _responses?.cancel();
    if (identical(_services.moneyBriefScheduler, _scheduler)) {
      _services.moneyBriefScheduler = null;
    }
    _scheduler.dispose();
    super.dispose();
  }

  Future<void> _start() => mounted
      ? startTrackingNotifications(context, _services.localNotifications)
      : Future.value();

  Future<BriefWords> _wordsFor(BriefMessage m) async {
    final formatter = await _services.formatterFor(m.brief.companyId);
    if (!mounted) throw StateError('The shell is gone');
    final on = m.at;
    return BriefWords(context, formatter, Date(on.year, on.month, on.day));
  }

  Future<({String title, String body})> _wordsOf(BriefMessage m) async {
    final words = await _wordsFor(m);
    final session = _services.auth.session.value;
    return words.message(
      m,
      // Never under App Lock: the message would show what the lock hides.
      names:
          _services.moneyBrief.prefs.showDetails &&
          !(session?.biometricEnabled ?? true),
      company: (session?.companies.length ?? 0) > 1
          ? session?.currentCompany?.displayName ?? ''
          : '',
    );
  }

  Future<void> _onResponse(LocalNotificationResponse r) async {
    const prefix = MoneyBriefScheduler.payloadPrefix;
    if (!r.payload.startsWith(prefix)) return;
    await _open(r.payload.substring(prefix.length));
  }

  Future<void> _open(String companyId) async {
    if (!mounted) return;
    if (!_gate.isOpen) {
      return _gate.notifyWhenOpen(() => unawaited(_open(companyId)));
    }
    final session = _services.auth.session.value;
    if (session == null) return;
    if (session.currentCompanyId != companyId) {
      final to = session.companies.where((c) => c.id == companyId).firstOrNull;
      if (to == null) return;
      await switchCompanyGuarded(context, to.id, companyName: to.displayName);
      if (!mounted || _services.auth.session.value?.currentCompanyId != to.id) {
        return;
      }
    }
    // An editor with changes asks first, as it does for every way out of it.
    if (!await _services.unsavedChangesGuard.confirmIfDirty(context)) return;
    if (mounted) GoRouter.of(context).go(kMoneyBriefRoute);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
